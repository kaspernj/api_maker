// @ts-check
import {EventEmitter} from "eventemitter3"

const events = new EventEmitter()

// Per-page tracking state. The first version seen becomes the loaded baseline;
// a later differing version means a deploy landed while the page was open.
const state = {
  loadedVersion: undefined,
  mismatchReported: false
}

/**
 * Tracks the deployed frontend version from session-status responses and emits
 * once when a newer release lands under an already-loaded page.
 * @param {string | undefined} version
 * @returns {boolean} whether a mismatch was just detected
 */
export const trackFrontendVersion = (version) => {
  if (!version) return false

  if (state.loadedVersion === undefined) {
    state.loadedVersion = version

    return false
  }

  if (state.loadedVersion !== version && !state.mismatchReported) {
    state.mismatchReported = true
    events.emit("onFrontendVersionMismatch", {loadedVersion: state.loadedVersion, deployedVersion: version})

    return true
  }

  return false
}

/** Resets the tracked state; used by tests and a full page reload. */
export const resetFrontendVersion = () => {
  state.loadedVersion = undefined
  state.mismatchReported = false
  events.removeAllListeners()
}

export const frontendVersionEvents = events
