import { actionState, handoffVerdict } from "./actionState";
import type { DeliverableCallback, StateName } from "./actionState";
import { entryOriginMatchPatterns } from "./generated/entryOrigins";
import { requestHandoff } from "./nativeMessaging";
import type { HandoffOutcome } from "./nativeMessaging";
import { retriedTabId } from "./retry";
import {
  isIdentityProviderOrigin,
  isSettledOnIdentityProvider,
  signInRequestFrom,
} from "./signInRequest";
import { tabSession } from "./tabSession";
import type { HandoffEnd } from "./tabSession";

const session = tabSession();
// Action state shares storage with the popup and Relay page.
const state = actionState();

/**
 * Tabs whose Sign-in request was just captured, waiting for the page it loaded to finish.
 * The load that carried the capture sends `tabs.onUpdated` a "loading" status, which
 * clears the action state, so an automatic Handoff started at capture would lose its
 * in-flight state and could never publish a failure. Memory only: if the worker is
 * evicted before the load completes, nothing starts and the toolbar action still works.
 */
const automaticStarts = new Set<number>();

/**
 * How long a captured page has to sit still before it starts a Handoff on its own. A
 * browser that still holds a provider session gets Entra's `form_post` page, which
 * finishes loading on the provider origin and submits itself to the Application from
 * its load handler. Waiting this long lets that submission begin, so the tab reads as
 * loading and no Bridge window opens for a sign-in the tab is finishing by itself.
 */
const automaticStartSettleMs = 500;

/**
 * The Handoff each tab is waiting on, so a tab that stops waiting can end it. The
 * settle wait above can still lose to a slow `form_post` page, and then the tab and the
 * Bridge each deliver a Callback carrying the same `state`. The Application spends it
 * on the first; the Devolutions Cloud encryption service answers the second with an
 * HTTP 500.
 */
const running = new Map<number, AbortController>();

// Main-frame navigations skip the initiator permission check in both engines, so the
// generated entry origins alone are enough to see the Application's cross-site POST or
// redirect into the identity provider. `requestBody` is what carries a SAML POST's
// fields; without it a POST arrives as a bare URL and replays as nothing.
chrome.webRequest.onBeforeRequest.addListener(
  // The annotation is only for `@types/chrome`, which types every listener as the
  // blocking one. This listener observes and never asks for "blocking", so the engines
  // ignore whatever it returns.
  (details): undefined => {
    if (details.tabId < 0) {
      return;
    }
    const request = signInRequestFrom(details);
    if (request === null) {
      return;
    }
    void session.recordCapture(details.tabId, request, Date.now());
    automaticStarts.add(details.tabId);
  },
  { urls: entryOriginMatchPatterns, types: ["main_frame"] },
  ["requestBody"],
);

/**
 * Drives the original tab to the Callback. Returns the state the tab is left in, or
 * null when it got there, because the tab arriving at the Application is the success
 * signal and there is no success badge.
 */
async function deliverCallback(
  tabId: number,
  callback: DeliverableCallback,
): Promise<StateName | null> {
  // Idle before the navigation rather than after it: a POST Callback's tab is about to
  // load the Relay page, which sets its own state if it finds nothing to submit, and a
  // clear arriving after that would wipe the only thing the user was told.
  await state.clear(tabId);
  if (callback.method !== "POST") {
    return navigate(tabId, callback.url);
  }
  // The Relay page reads this and deletes it as it reads, so it has to be there before
  // the tab is sent to it. A tab that never gets there must not leave the assertion
  // behind, and `takeCallback` is the delete.
  await session.storeCallback(tabId, { url: callback.url, fields: callback.fields });
  const failure = await navigate(tabId, chrome.runtime.getURL("relay.html"));
  if (failure !== null) {
    await session.takeCallback(tabId);
  }
  return failure;
}

async function navigate(tabId: number, url: string): Promise<StateName | null> {
  try {
    await chrome.tabs.update(tabId, { url });
  } catch (error) {
    // Nothing explained this one: the Bridge is done and the tab never moved.
    console.debug("Enterprise SSO Bridge: could not navigate the tab", error);
    return "unknownReason";
  }
  return null;
}

/**
 * Whether the tab is still resting on the provider page the Handoff started from. The
 * host permissions reveal a tab's URL only while it is on an entry origin, and
 * `activeTab` only until it navigates, so an unreadable URL means the tab left. A tab
 * that is loading has left too, even though its URL has not changed yet.
 */
async function isWaitingOnIdentityProvider(tabId: number): Promise<boolean> {
  try {
    return isSettledOnIdentityProvider(await chrome.tabs.get(tabId));
  } catch {
    // The tab is gone.
    return false;
  }
}

/** The console is where `detail` lives. None of it is ever shown to the user. */
function logOutcome(outcome: HandoffOutcome, name: StateName) {
  const detail =
    outcome.outcome === "disconnected"
      ? outcome.detail
      : outcome.outcome === "response" && outcome.response.result === "error"
        ? outcome.response.detail
        : undefined;
  console.debug("Enterprise SSO Bridge:", name, detail ?? "");
}

/**
 * Where a Handoff came from. A toolbar click has to be on a sign-in page; Try again
 * has been on one already and replays the capture that survived the failure. A capture
 * starts one on its own, which the Bridge runs only for a Pre-approved Application.
 */
type Start =
  { from: "click"; tabUrl: string | undefined } | { from: "retry" } | { from: "capture" };

async function runHandoff(tabId: number, start: Start) {
  const trigger = start.from === "capture" ? "automatic" : "manual";
  if (!(await session.claimHandoff(tabId, Date.now(), trigger))) {
    // A Handoff is already running for this tab and the Bridge window has the user's
    // attention. A second click is not a second sign-in. An automatic start is also
    // refused shortly after the tab's last Handoff, which is what stops an Application
    // that answers its Callback with a fresh authorization from signing in forever.
    return;
  }
  // Every exit from here releases the claim, or the tab could never start another
  // Handoff. Only a terminal success spends the capture.
  let end: HandoffEnd = "failure";
  try {
    if (start.from === "click" && !isIdentityProviderOrigin(start.tabUrl)) {
      await state.show(tabId, "wrongPage");
      return;
    }
    await state.show(tabId, "inFlight");
    const request = await session.readCapture(tabId, Date.now());
    if (request === null) {
      // Nothing to replay: the capture aged out, or Gecko missed the Sign-in request
      // issued before its listener was primed. Both send the user back to the
      // Application's login page, which is what this copy says.
      await state.settle(tabId, "cannotStart");
      return;
    }
    const abandon = new AbortController();
    running.set(tabId, abandon);
    const outcome = await requestHandoff(request, trigger, { signal: abandon.signal });
    const verdict = handoffVerdict(outcome);
    if ("state" in verdict) {
      logOutcome(outcome, verdict.state);
      await state.settle(tabId, verdict.state);
      return;
    }
    // The abort in `tabs.onUpdated` waits for the tab's next page to finish loading, so
    // the Bridge can still answer first, while the tab is mid-way through submitting
    // its own Callback. Navigating it to ours then would cancel that submission and
    // replay a spent `state`.
    if (!(await isWaitingOnIdentityProvider(tabId))) {
      console.debug("Enterprise SSO Bridge: tab left the provider, Callback dropped");
      await state.settle(tabId, "idle");
      return;
    }
    const failure = await deliverCallback(tabId, verdict.deliver);
    if (failure !== null) {
      await state.settle(tabId, failure);
      return;
    }
    end = "success";
  } finally {
    running.delete(tabId);
    await session.finishHandoff(tabId, end, Date.now());
  }
}

chrome.action.onClicked.addListener((tab) => {
  // `activeTab` grants the URL for the moment of the interaction, so read it before
  // anything is awaited rather than asking for it again after the Bridge replies.
  const { id, url } = tab;
  if (id === undefined || id < 0) {
    return;
  }
  void runHandoff(id, { from: "click", tabUrl: url });
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  const tabId = retriedTabId(message);
  if (tabId === null) {
    return false;
  }
  // The clear is what the button promises, and it happens even if the Handoff below
  // cannot start, so Try again is never a dead end with the popup still attached.
  void state.clear(tabId).then(() => runHandoff(tabId, { from: "retry" }));
  sendResponse();
  return false;
});

// Without the `tabs` permission a navigation away from an entry origin arrives with no
// URL, so the load itself is the signal. A Handoff never moves the tab before its
// Callback, so a load mid-Handoff is either the Callback or the tab leaving on its own,
// and both want the badge cleared.
chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (changeInfo.status === "loading") {
    void state.clear(tabId);
  }
  // Only a finished load is read: while a navigation is pending the tab can still
  // report the provider page it is leaving.
  if (changeInfo.status === "complete" && !isIdentityProviderOrigin(tab.url)) {
    running.get(tabId)?.abort();
  }
  // The host permissions reveal the URL only while the tab is on an entry origin. A page
  // that already left the provider, because the browser still had a provider session
  // and was sent straight back, has nothing for the Bridge to sign in to.
  if (
    changeInfo.status === "complete" &&
    automaticStarts.delete(tabId) &&
    isIdentityProviderOrigin(tab.url)
  ) {
    void startWhenSettled(tabId);
  }
});

async function startWhenSettled(tabId: number) {
  await new Promise((resolve) => setTimeout(resolve, automaticStartSettleMs));
  if (await isWaitingOnIdentityProvider(tabId)) {
    await runHandoff(tabId, { from: "capture" });
  }
}

chrome.tabs.onRemoved.addListener((tabId) => {
  running.get(tabId)?.abort();
  automaticStarts.delete(tabId);
  void session.forgetTab(tabId);
});
