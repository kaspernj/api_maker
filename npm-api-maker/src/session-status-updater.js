// @ts-check
import * as inflection from "inflection"
import Devise from "./devise.js"
import Logger from "./logger.js"
import config from "./config.js"
import wakeEvent from "wake-event"
import {trackFrontendVersion} from "./frontend-version.js" // eslint-disable-line sort-imports

const logger = new Logger({name: "ApiMaker / SessionStatusUpdater"})
const shared = {}

// logger.setDebug(true)

/**
 * @typedef {object} SessionStatusScope
 * @property {string | number | null} [primaryKey]
 * @property {boolean} signedIn
 */

/**
 * @typedef {object} SessionStatusResult
 * @property {string} [csrf_token]
 * @property {{renewSessionOnStatus?: boolean}} [devise]
 * @property {Record<string, SessionStatusScope>} scopes
 * @property {string} [shadow_session_token]
 * @property {string} [frontend_version]
 */

/**
 * @typedef {Omit<SessionStatusResult, "devise" | "scopes"> & {
 *   devise?: {renew_session_on_status?: boolean},
 *   scopes: Record<string, {primary_key?: string | number | null, signed_in: boolean}>
 * }} SessionStatusResponse
 */

/**
 * @param {SessionStatusResponse} response
 * @returns {SessionStatusResult}
 */
const normalizeSessionStatus = (response) => ({
  ...response,
  devise: {renewSessionOnStatus: response.devise?.renew_session_on_status},
  scopes: Object.fromEntries(Object.entries(response.scopes).map(([name, scope]) => (
    [name, {primaryKey: scope.primary_key, signedIn: scope.signed_in}]
  )))
})

/**
 * @typedef {object} SessionStatusUpdaterArgs
 * @property {number} [timeout]
 * @property {boolean} [useMetaElement]
 */

/** Tracks session and CSRF token freshness. */
export default class ApiMakerSessionStatusUpdater {
  /**
   * Returns the shared session-status updater instance.
   * @param {SessionStatusUpdaterArgs} [args]
   * @returns {ApiMakerSessionStatusUpdater}
   */
  static current(args) {
    if (!shared.apiMakerSessionStatusUpdater) {
      shared.apiMakerSessionStatusUpdater = new ApiMakerSessionStatusUpdater(args)
    }

    return shared.apiMakerSessionStatusUpdater
  }

  /**
   * Sets up session-status polling and browser wake/online listeners.
   * @param {SessionStatusUpdaterArgs} [args]
   */
  constructor(args = {}) {
    this.events = {}
    this.sessionVersion = 0
    this.timeout = args.timeout || 600000

    if ("useMetaElement" in args) {
      this.useMetaElement = args.useMetaElement
    } else if (typeof document === "undefined") {
      this.useMetaElement = false
    } else {
      this.useMetaElement = true
    }

    if (typeof window != "undefined") {
      this.connectOnlineEvent()
      window.addEventListener("storage", this.onOtherTabSignOut)
    }

    if (typeof document != "undefined") {
      this.connectVisibilityEvents()
    }

    this.connectWakeEvent()
    this.connectDeviseEvents()
  }

  /** Re-checks session state when the browser comes back online. */
  connectOnlineEvent() {
    window.addEventListener("online", () => this.checkSessionStatus(), false)
  }

  /** Re-checks session state when the device wakes from sleep. */
  connectWakeEvent() {
    wakeEvent(this.checkSessionOnSignal)
  }

  /**
   * Re-checks session state when the user returns to a backgrounded tab/app.
   * The `wake-event` package only fires on multi-second device-sleep drift, so
   * it misses iOS Safari tab suspension; visibilitychange/focus/pageshow cover
   * that, surfacing an expired session the moment the user returns.
   */
  connectVisibilityEvents() {
    document.addEventListener("visibilitychange", this.refreshOnReturnToForeground, false)
    document.addEventListener("resume", this.checkSessionOnSignal)

    if (typeof window != "undefined") {
      window.addEventListener("focus", this.refreshOnReturnToForeground, false)
      window.addEventListener("pageshow", this.refreshOnReturnToForeground, false)
    }
  }

  /**
   * Schedules a debounced session-status refresh when the page becomes visible
   * again. visibilitychange, focus and pageshow can fire together on return, so
   * the refresh is collapsed into a single request.
   */
  refreshOnReturnToForeground = () => {
    if (typeof document != "undefined" && document.visibilityState && document.visibilityState != "visible") {
      return
    }

    if (this.returnRefreshTimeout) return

    this.returnRefreshTimeout = setTimeout(() => {
      this.returnRefreshTimeout = undefined
      this.checkSessionStatus()
    }, 50)
  }

  /**
   * Sign-in rotates the CSRF token server-side, so any cached pre-sign-in token
   * is now invalid. Clear it so the next request re-reads the fresh token from
   * the meta element instead of reusing a stale value (a popup sign-in refreshes
   * the meta but not this cache).
   */
  connectDeviseEvents() {
    Devise.events().on("onDeviseSignIn", () => {
      this.sessionVersion++
      this.clearCsrfToken()
    })
    Devise.events().on("onDeviseSignOut", () => this.sessionVersion++)
  }

  async getCsrfToken() {
    if (this.csrfToken) {
      logger.debug(`Get CSRF token from set variable: ${this.csrfToken}`)

      return this.csrfToken
    }

    if (this.useMetaElement) {
      const csrfTokenElement = document.querySelector("meta[name='csrf-token']")

      if (csrfTokenElement) {
        logger.debug(() => `Get CSRF token from meta element: ${csrfTokenElement.getAttribute("content")}`)

        this.csrfToken = csrfTokenElement.getAttribute("content")

        return this.csrfToken
      }
    }

    logger.debug("Updating session status because no CSRF token set yet")
    await this.updateSessionStatus()

    if (this.csrfToken) {
      logger.debug(() => `Returning CSRF token after updating session status: ${this.csrfToken}`)

      return this.csrfToken
    }

    logger.debug("No CSRF token available after updating session status")

    return undefined
  }

  /**
   * Requests the latest backend session-status payload.
   * @param {"GET" | "POST"} [method]
   * @returns {Promise<SessionStatusResponse>}
   */
  sessionStatus(method = "POST") {
    return new Promise((resolve, reject) => {
      const host = config.getHost()
      let requestPath = ""

      if (host) requestPath += host

      requestPath += "/api_maker/session_statuses"

      const xhr = new XMLHttpRequest()
      xhr.open(method, requestPath, true)
      xhr.onload = () => {
        if (xhr.status < 200 || xhr.status >= 300) {
          reject(new Error(`Session status request failed with code: ${xhr.status}`))

          return
        }

        try {
          resolve(JSON.parse(xhr.responseText))
        } catch (error) {
          reject(error)
        }
      }
      xhr.onerror = () => {
        reject(new Error("Session status request failed"))
      }
      xhr.send()
    })
  }

  /**
   * Clears the cached CSRF token so the next request re-fetches a fresh one
   * instead of reusing a value a prior `invalid_authenticity_token` response
   * has already proven to be invalid for the current session.
   */
  clearCsrfToken() {
    this.csrfToken = undefined
  }

  /**
   * Registers a callback for frontend sign-out detection.
   * @param {Function} callback
   */
  onSignedOut(callback) {
    // @ts-expect-error
    this.addEvent("onSignedOut", callback)
  }

  /**
   * Starts or refreshes the periodic session-status timer.
   * @param {number} [timeout] Milliseconds between checks.
   */
  startTimeout(timeout = this.timeout) {
    logger.debug("startTimeout")

    if (this.updateTimeout)
      clearTimeout(this.updateTimeout)

    this.updateTimeout = setTimeout(
      () => {
        this.startTimeout(timeout)
        this.checkSessionStatus()
      },
      timeout
    )
  }

  /** Stops the periodic session-status timer if it is running. */
  stopTimeout() {
    if (this.updateTimeout)
      clearTimeout(this.updateTimeout)
  }

  /**
   * @param {StorageEvent} event
   * @returns {Promise<void> | undefined}
   */
  onOtherTabSignOut = (event) => {
    if (event.key === Devise.signOutStorageKey && event.newValue === "1") {
      return this.checkSessionOnSignal()
    }
  }

  /** @returns {Promise<void>} A forced check after resume or another tab's sign-out. */
  checkSessionOnSignal = () => this.checkSessionStatus({force: true})

  /**
   * Checks the session using the consumer's renewal policy.
   * @param {{force?: boolean}} [options]
   */
  checkSessionStatus = async ({force = false} = {}) => {
    if (!force && typeof document !== "undefined" && document.visibilityState === "hidden") return
    if (this.checkingSession) {
      this.checkAgain ||= force

      return
    }

    const renewSession = globalThis.apiMakerRenewSessionOnStatus ?? this.renewSessionOnStatus ?? true

    if (!renewSession && !Devise.registeredScopes().some((scope) => Devise.current().getCurrentScope(scope))) return

    this.checkingSession = true

    try {
      await this.updateSessionStatus(renewSession ? "POST" : "GET", true)
    } finally {
      this.checkingSession = false

      if (this.checkAgain) {
        this.checkAgain = false
        await this.checkSessionOnSignal()
      }
    }
  }

  /**
   * Fetches the latest session status and applies it locally.
   *
   * A sign-in rotates the CSRF token. A sessionStatus() that started before the
   * rotation returns the pre-rotation token, so if the token changed while we
   * were in flight, applying the stale result would clobber the fresh token.
   * Skip in that case, and log it: a silent skip is exactly what made this
   * failure mode invisible in bug reports.
   * @param {"GET" | "POST"} [method]
   * @param {boolean} [compareIdentity]
   */
  updateSessionStatus = async (method = "POST", compareIdentity = method === "GET") => {
    logger.debug("updateSessionStatus")

    const csrfTokenAtRequestStart = this.currentMetaCsrfToken()
    const sessionVersionAtRequestStart = this.sessionVersion

    let result

    try {
      result = await this.sessionStatus(method)
    } catch (error) {
      // A failed refresh must not silently keep a token that is already known
      // to be invalid. Surface it (a silent no-op here is exactly what made
      // the invalid_authenticity_token retry loop invisible in bug reports).
      console.warn(`Session status update failed: ${error}`)

      return
    }

    if (compareIdentity && sessionVersionAtRequestStart !== this.sessionVersion) return
    if (csrfTokenAtRequestStart !== this.currentMetaCsrfToken()) {
      console.warn("Skipping stale session-status result: csrf token changed during the request")

      return
    }

    if (method === "GET" && Object.entries(normalizeSessionStatus(result).scopes).some(([scopeName, scope]) => this.scopeChanged(scopeName, scope))) {
      // Devise clears expired credentials during the explicit refresh and the
      // next sign-in needs the CSRF token for that new session.
      try {
        result = await this.sessionStatus("POST")
      } catch {
        // The probe still established that the locally cached identity expired.
      }

      if (sessionVersionAtRequestStart !== this.sessionVersion || csrfTokenAtRequestStart !== this.currentMetaCsrfToken()) return
    }

    this.applyResult(result, compareIdentity)
  }

  /**
   * Reads the CSRF token from the meta element, or undefined when there is no
   * meta element (React Native / Expo) or it has not been rendered yet.
   * @returns {string | undefined}
   */
  currentMetaCsrfToken() {
    if (!this.useMetaElement) return undefined

    return document.querySelector("meta[name='csrf-token']")?.getAttribute("content")
  }

  /**
   * @param {SessionStatusResponse} response
   * @param {boolean} [compareIdentity]
   * @returns {void}
   */
  applyResult(response, compareIdentity = false) {
    const result = normalizeSessionStatus(response)

    logger.debug(() => `Result: ${JSON.stringify(result, null, 2)}`)

    trackFrontendVersion(response.frontend_version)

    if (result.devise?.renewSessionOnStatus !== undefined) {
      this.renewSessionOnStatus = result.devise.renewSessionOnStatus
    }

    this.updateMetaElementsFromResult(result)
    this.updateUserSessionsFromResult(result, compareIdentity)
  }

  /**
   * Updates the cached and DOM CSRF token from one session-status response.
   * @param {SessionStatusResult} result
   */
  updateMetaElementsFromResult(result) {
    logger.debug("updateMetaElementsFromResult")

    if (!result.csrf_token) {
      return
    }

    this.csrfToken = result.csrf_token

    if (this.useMetaElement) {
      const csrfTokenElement = document.querySelector("meta[name='csrf-token']")

      if (csrfTokenElement) {
        logger.debug(() => `Changing token from "${csrfTokenElement.getAttribute("content")}" to "${result.csrf_token}"`)
        csrfTokenElement.setAttribute("content", result.csrf_token)
      } else {
        logger.debug("csrf token element couldn't be found")
      }
    }
  }

  /**
   * Applies each returned scope status to the frontend Devise cache.
   * @param {SessionStatusResult} result
   * @param {boolean} [compareIdentity]
   */
  updateUserSessionsFromResult(result, compareIdentity = false) {
    for (const scopeName in result.scopes) {
      this.updateUserSessionScopeFromResult(scopeName, result.scopes[scopeName], compareIdentity)
    }
  }

  /**
   * @param {string} scopeName
   * @param {SessionStatusScope} scope
   * @param {boolean} [compareIdentity]
   * @returns {boolean} Whether the local identity is no longer active.
   */
  scopeChanged(scopeName, scope, compareIdentity = true) {
    const currentUser = Devise.current().getCurrentScope(scopeName)

    if (!currentUser) return false
    if (!scope.signedIn) return true

    const primaryKey = scope.primaryKey

    return compareIdentity && primaryKey !== undefined && primaryKey !== null && String(primaryKey) !== String(currentUser.primaryKey())
  }

  /**
   * Applies one scope's signed-in state to the frontend Devise cache.
   * @param {string} scopeName
   * @param {SessionStatusScope} scope
   * @param {boolean} [compareIdentity]
   */
  updateUserSessionScopeFromResult(scopeName, scope, compareIdentity = false) {
    const deviseIsSignedInMethodName = `is${inflection.camelize(scopeName)}SignedIn`

    if (!(deviseIsSignedInMethodName in Devise)) {
      throw new Error(`No such method in Devise: ${deviseIsSignedInMethodName}`)
    }

    if (this.scopeChanged(scopeName, scope, compareIdentity)) {
      logger.debug(() => `${inflection.camelize(scopeName)} session changed on the backend`)

      Devise.setSignedOut({scope: scopeName})
      Devise.callSignOutEvent({scope: scopeName}, false)
    }
  }
}
