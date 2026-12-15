// @ts-check
import {frontendVersionEvents, resetFrontendVersion, trackFrontendVersion} from "../src/frontend-version.js"
import {jest} from "@jest/globals"

describe("trackFrontendVersion", () => {
  beforeEach(() => {
    resetFrontendVersion()
  })

  it("records the first seen version as the baseline without emitting", () => {
    const listener = jest.fn()
    frontendVersionEvents.on("onFrontendVersionMismatch", listener)

    expect(trackFrontendVersion("v1")).toBe(false)
    expect(listener).not.toHaveBeenCalled()
  })

  it("emits once when a newer version lands under the loaded page", () => {
    const listener = jest.fn()
    frontendVersionEvents.on("onFrontendVersionMismatch", listener)

    trackFrontendVersion("v1")

    expect(trackFrontendVersion("v2")).toBe(true)
    expect(listener).toHaveBeenCalledWith({loadedVersion: "v1", deployedVersion: "v2"})
  })

  it("does not re-emit while the mismatch is already reported", () => {
    const listener = jest.fn()
    frontendVersionEvents.on("onFrontendVersionMismatch", listener)

    trackFrontendVersion("v1")
    trackFrontendVersion("v2")
    trackFrontendVersion("v3")

    expect(listener).toHaveBeenCalledTimes(1)
  })

  it("ignores missing versions", () => {
    const listener = jest.fn()
    frontendVersionEvents.on("onFrontendVersionMismatch", listener)

    expect(trackFrontendVersion(undefined)).toBe(false)
    expect(listener).not.toHaveBeenCalled()
  })
})
