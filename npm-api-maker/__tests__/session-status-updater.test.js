// @ts-check
import ApiMakerSessionStatusUpdater from "../src/session-status-updater.js"
import Devise from "../src/devise.js"
import {frontendVersionEvents, resetFrontendVersion} from "../src/frontend-version.js" // eslint-disable-line sort-imports
import {jest} from "@jest/globals" // eslint-disable-line sort-imports

const setMetaCsrfToken = (value) => {
  let metaElement = document.querySelector("meta[name='csrf-token']")

  if (!metaElement) {
    metaElement = document.createElement("meta")
    metaElement.setAttribute("name", "csrf-token")
    document.head.appendChild(metaElement)
  }

  metaElement.setAttribute("content", value)
}

describe("ApiMakerSessionStatusUpdater", () => {
  afterEach(() => {
    jest.restoreAllMocks()

    document.querySelector("meta[name='csrf-token']")?.remove()
  })

  it("returns undefined when session status does not provide a csrf token", async() => {
    const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})

    jest.spyOn(updater, "sessionStatus").mockResolvedValue({scopes: {}})

    await expect(updater.getCsrfToken()).resolves.toBeUndefined()
  })

  it("refreshes session status once when the page returns to the foreground from a burst of signals", () => {
    jest.useFakeTimers()

    try {
      Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "visible"})

      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const update = jest.spyOn(updater, "checkSessionStatus").mockResolvedValue(undefined)

      // visibilitychange + focus + pageshow can all fire together on return.
      updater.refreshOnReturnToForeground()
      updater.refreshOnReturnToForeground()
      updater.refreshOnReturnToForeground()

      jest.advanceTimersByTime(60)

      expect(update).toHaveBeenCalledTimes(1)
    } finally {
      jest.useRealTimers()
    }
  })

  it("does not refresh session status while the page is hidden", () => {
    jest.useFakeTimers()

    try {
      Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "hidden"})

      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const update = jest.spyOn(updater, "checkSessionStatus").mockResolvedValue(undefined)

      updater.refreshOnReturnToForeground()
      jest.advanceTimersByTime(60)

      expect(update).not.toHaveBeenCalled()
    } finally {
      jest.useRealTimers()
    }
  })

  it("uses the renewing POST by default", async() => {
    Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "visible"})
    const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
    const status = jest.spyOn(updater, "sessionStatus").mockResolvedValue({scopes: {}})

    await updater.checkSessionStatus()

    expect(status.mock.calls).toEqual([["POST"]])
  })

  it("emits a frontend version mismatch when the deployed version changes", async() => {
    resetFrontendVersion()
    const listener = jest.fn()
    frontendVersionEvents.on("onFrontendVersionMismatch", listener)

    const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
    jest.spyOn(updater, "sessionStatus")
      .mockResolvedValueOnce({scopes: {}, frontend_version: "v1"})
      .mockResolvedValueOnce({scopes: {}, frontend_version: "v2"})

    await updater.updateSessionStatus()
    await updater.updateSessionStatus()

    expect(listener).toHaveBeenCalledWith({loadedVersion: "v1", deployedVersion: "v2"})
  })

  describe("read-only browser checks", () => {
    const currentUser = {primaryKey: () => 1}
    const signedIn = {signed_in: true, primary_key: "1"}

    beforeEach(() => {
      globalThis.apiMakerRenewSessionOnStatus = false
      Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "visible"})
      Devise.addUserScope("user")
      jest.spyOn(Devise.current(), "getCurrentScope").mockReturnValue(currentUser)
    })

    afterEach(() => {
      delete globalThis.apiMakerRenewSessionOnStatus
    })

    it("learns the renewal policy from status responses without a Rails page", async() => {
      delete globalThis.apiMakerRenewSessionOnStatus
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const status = jest.spyOn(updater, "sessionStatus")
        .mockResolvedValueOnce({devise: {renew_session_on_status: false}, scopes: {}})
        .mockResolvedValueOnce({scopes: {user: signedIn}})

      await updater.updateSessionStatus()
      await updater.checkSessionStatus()

      expect(status.mock.calls).toEqual([["POST"], ["GET"]])
    })

    it("uses only the GET probe when the same account is active", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const status = jest.spyOn(updater, "sessionStatus").mockResolvedValue({scopes: {user: signedIn}})
      const signOut = jest.spyOn(Devise, "setSignedOut")

      await updater.checkSessionStatus()

      expect(status.mock.calls).toEqual([["GET"]])
      expect(signOut).not.toHaveBeenCalled()
    })

    it("refreshes CSRF and signs the stale browser account out when the backend account changed", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const scopes = {user: {signed_in: true, primary_key: 2}}
      const status = jest.spyOn(updater, "sessionStatus")
        .mockResolvedValueOnce({scopes})
        .mockResolvedValueOnce({scopes, csrf_token: "fresh"})
      const signOut = jest.spyOn(Devise, "setSignedOut")

      await updater.checkSessionStatus()

      expect(status.mock.calls).toEqual([["GET"], ["POST"]])
      expect(signOut).toHaveBeenCalledWith({scope: "user"})
      expect(updater.csrfToken).toBe("fresh")
    })

    it("checks a hidden tab on resume and clears the stale account without sending a storage signal", async() => {
      Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "hidden"})
      const addListener = jest.spyOn(document, "addEventListener")
      const storageSignal = jest.spyOn(Storage.prototype, "setItem")
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const scopes = {user: {signed_in: true, primary_key: 2}}
      const status = jest.spyOn(updater, "sessionStatus").mockResolvedValue({scopes})
      const signOut = jest.spyOn(Devise, "setSignedOut")

      expect(addListener).toHaveBeenCalledWith("resume", updater.checkSessionOnSignal)
      await updater.checkSessionOnSignal()

      expect(status.mock.calls).toEqual([["GET"], ["POST"]])
      expect(signOut).toHaveBeenCalledWith({scope: "user"})
      expect(storageSignal).not.toHaveBeenCalled()
    })

    it("verifies another tab's sign-out signal before changing the local session", async() => {
      Object.defineProperty(document, "visibilityState", {configurable: true, get: () => "hidden"})
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const status = jest.spyOn(updater, "sessionStatus").mockResolvedValue({scopes: {user: signedIn}})
      const signOut = jest.spyOn(Devise, "setSignedOut")

      await updater.onOtherTabSignOut(new StorageEvent("storage", {key: Devise.signOutStorageKey, newValue: "1"}))

      expect(status.mock.calls).toEqual([["GET"]])
      expect(signOut).not.toHaveBeenCalled()
    })

    it("runs a fresh check when a sign-out signal arrives during an existing probe", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const result = {scopes: {user: signedIn}}
      let finishProbe
      const status = jest.spyOn(updater, "sessionStatus")
        .mockImplementationOnce(() => new Promise((resolve) => { finishProbe = resolve }))
        .mockResolvedValue(result)

      const pending = updater.checkSessionStatus()

      await updater.checkSessionOnSignal()
      finishProbe(result)
      await pending

      expect(status.mock.calls).toEqual([["GET"], ["GET"]])
    })

    it("ignores an expired response from before a newer local sign-in", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const status = jest.spyOn(updater, "sessionStatus").mockImplementation(async() => {
        Devise.events().emit("onDeviseSignIn", {scope: "user"})
        return {scopes: {user: {signed_in: false}}}
      })
      const signOut = jest.spyOn(Devise, "setSignedOut")

      await updater.checkSessionStatus()

      expect(status.mock.calls).toEqual([["GET"]])
      expect(signOut).not.toHaveBeenCalled()
    })
  })

  it("signals an explicit sign-out to other browser tabs", () => {
    const setItem = jest.spyOn(Storage.prototype, "setItem")
    const removeItem = jest.spyOn(Storage.prototype, "removeItem")

    Devise.callSignOutEvent({scope: "user"})

    expect(setItem).toHaveBeenCalledWith(Devise.signOutStorageKey, "1")
    expect(removeItem).toHaveBeenCalledWith(Devise.signOutStorageKey)
  })

  describe("updateSessionStatus rotation guard", () => {
    it("applies the result when the csrf token did not change during the request", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: true})
      const applyResult = jest.spyOn(updater, "applyResult").mockReturnValue(undefined)
      jest.spyOn(updater, "sessionStatus").mockResolvedValue({csrf_token: "fresh", scopes: {}})

      setMetaCsrfToken("stable")

      await updater.updateSessionStatus()

      expect(applyResult).toHaveBeenCalledTimes(1)
    })

    it("skips and logs when the csrf token rotated while the request was in flight", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: true})
      const applyResult = jest.spyOn(updater, "applyResult").mockReturnValue(undefined)
      const warn = jest.spyOn(console, "warn").mockImplementation(() => {})

      // A sign-in rotates the token while sessionStatus() is still in flight.
      jest.spyOn(updater, "sessionStatus").mockImplementation(async() => {
        setMetaCsrfToken("rotated-by-signin")
        return {csrf_token: "stale", scopes: {}}
      })

      setMetaCsrfToken("original")

      await updater.updateSessionStatus()

      expect(applyResult).not.toHaveBeenCalled()
      expect(warn).toHaveBeenCalledTimes(1)
    })

    it("applies the result when there is no meta element (React Native)", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      const applyResult = jest.spyOn(updater, "applyResult").mockReturnValue(undefined)
      jest.spyOn(updater, "sessionStatus").mockResolvedValue({csrf_token: "fresh", scopes: {}})

      await updater.updateSessionStatus()

      expect(applyResult).toHaveBeenCalledTimes(1)
    })
  })

  describe("session status failure handling", () => {
    it("rejects when the session status response is not 2xx", async() => {
      const xhrInstance = {
        status: 500,
        responseText: "{}",
        open: jest.fn(),
        send: jest.fn(() => xhrInstance.onload())
      }

      jest.spyOn(global, "XMLHttpRequest").mockImplementation(() => xhrInstance)

      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})

      await expect(updater.sessionStatus()).rejects.toThrow("Session status request failed with code: 500")
    })

    it("does not apply and logs when the session status request fails", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: true})
      const applyResult = jest.spyOn(updater, "applyResult").mockReturnValue(undefined)
      const warn = jest.spyOn(console, "warn").mockImplementation(() => {})

      jest.spyOn(updater, "sessionStatus").mockRejectedValue(new Error("Session status request failed with code: 500"))

      setMetaCsrfToken("stable")

      await updater.updateSessionStatus()

      expect(applyResult).not.toHaveBeenCalled()
      expect(warn).toHaveBeenCalledTimes(1)
    })

    it("clears the cached csrf token", async() => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})
      jest.spyOn(updater, "sessionStatus").mockResolvedValue({csrf_token: "fresh", scopes: {}})

      await updater.updateSessionStatus()
      expect(updater.csrfToken).toBe("fresh")

      updater.clearCsrfToken()
      expect(updater.csrfToken).toBeUndefined()
    })
  })

  describe("csrf token cache on devise sign-in", () => {
    it("clears the cached csrf token when a scope signs in", () => {
      const updater = new ApiMakerSessionStatusUpdater({useMetaElement: false})

      // A pre-sign-in cached token is stale once the session rotates on sign-in.
      updater.csrfToken = "stale"

      Devise.events().emit("onDeviseSignIn", {scope: "user"})

      expect(updater.csrfToken).toBeUndefined()
    })
  })
})
