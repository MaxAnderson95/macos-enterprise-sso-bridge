import { describe, expect, it } from "vitest";
import { requestHandoff } from "../src/nativeMessaging";
import type { NativePort } from "../src/nativeMessaging";
import type { SignInRequest } from "../src/protocol";

const request: SignInRequest = {
  url: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
  method: "GET",
};

/** A port whose two events the test fires by hand, in whichever order it wants. */
function fakePort() {
  const messageListeners: ((message: unknown) => void)[] = [];
  const disconnectListeners: (() => void)[] = [];
  const posted: unknown[] = [];
  let disconnected = false;

  const port: NativePort = {
    postMessage: (message) => posted.push(message),
    disconnect: () => {
      disconnected = true;
    },
    onMessage: { addListener: (listener) => messageListeners.push(listener) },
    onDisconnect: { addListener: (listener) => disconnectListeners.push(listener) },
  };

  return {
    port,
    posted,
    get disconnected() {
      return disconnected;
    },
    deliver: (message: unknown) => messageListeners.forEach((listener) => listener(message)),
    close: () => disconnectListeners.forEach((listener) => listener()),
  };
}

describe("requestHandoff", () => {
  it("sends exactly one versioned request frame", async () => {
    const fake = fakePort();
    const settled = requestHandoff(request, "manual", { connect: () => fake.port });
    fake.deliver({ result: "declined" });
    await settled;

    expect(fake.posted).toEqual([
      { version: 2, trigger: "manual", url: request.url, method: "GET" },
    ]);
  });

  it("resolves on the terminal response and leaves the port to the Bridge", async () => {
    const fake = fakePort();
    const settled = requestHandoff(request, "manual", { connect: () => fake.port });
    fake.deliver({ result: "callback", url: "https://app.example.com/sso/acs", method: "GET" });

    await expect(settled).resolves.toEqual({
      outcome: "response",
      response: { result: "callback", url: "https://app.example.com/sso/acs", method: "GET" },
    });
    // Disconnecting here would kill the native host, and the Bridge stays alive after a
    // failure response so its window can explain what happened until the user closes it.
    expect(fake.disconnected).toBe(false);
  });

  it("tells a disconnect with no reply apart from a response", async () => {
    const fake = fakePort();
    const settled = requestHandoff(request, "manual", { connect: () => fake.port });
    fake.close();

    await expect(settled).resolves.toEqual({ outcome: "disconnected" });
  });

  // The Bridge exits after its terminal response, so the port always closes. The
  // response has to win that race or every successful Handoff would read as a crash.
  it("keeps the response when the port closes straight afterwards", async () => {
    const fake = fakePort();
    const settled = requestHandoff(request, "manual", { connect: () => fake.port });
    fake.deliver({ result: "declined" });
    fake.close();

    await expect(settled).resolves.toEqual({
      outcome: "response",
      response: { result: "declined" },
    });
  });

  it("reports a message it cannot read without pretending it was an error", async () => {
    const fake = fakePort();
    const settled = requestHandoff(request, "manual", { connect: () => fake.port });
    fake.deliver({ result: "shrug" });

    await expect(settled).resolves.toEqual({
      outcome: "unreadable",
      message: { result: "shrug" },
    });
  });

  it("reports a connect that throws as a disconnect", async () => {
    await expect(
      requestHandoff(request, "manual", {
        connect: () => {
          throw new Error("Specified native messaging host not found.");
        },
      }),
    ).resolves.toEqual({
      outcome: "disconnected",
      detail: "Error: Specified native messaging host not found.",
    });
  });

  // A tab that finished the sign-in on its own must not get the Bridge's Callback too,
  // and the Bridge window it no longer needs has to go away.
  it("settles as abandoned and ends the Bridge when aborted", async () => {
    const fake = fakePort();
    const abandon = new AbortController();
    const settled = requestHandoff(request, "automatic", {
      signal: abandon.signal,
      connect: () => fake.port,
    });
    abandon.abort();
    fake.deliver({ result: "callback", url: "https://app.example.com/sso/acs", method: "GET" });

    await expect(settled).resolves.toEqual({ outcome: "abandoned" });
    expect(fake.disconnected).toBe(true);
  });

  // The Bridge may be keeping a failure on screen for the user to read.
  it("leaves the port alone when aborted after the response", async () => {
    const fake = fakePort();
    const abandon = new AbortController();
    const settled = requestHandoff(request, "manual", {
      signal: abandon.signal,
      connect: () => fake.port,
    });
    fake.deliver({ result: "error", code: "internal", detail: "boom" });
    abandon.abort();

    await expect(settled).resolves.toMatchObject({ outcome: "response" });
    expect(fake.disconnected).toBe(false);
  });

  it("never connects when already aborted", async () => {
    let connected = false;
    const abandon = new AbortController();
    abandon.abort();

    await expect(
      requestHandoff(request, "manual", {
        signal: abandon.signal,
        connect: () => {
          connected = true;
          return fakePort().port;
        },
      }),
    ).resolves.toEqual({ outcome: "abandoned" });
    expect(connected).toBe(false);
  });
});
