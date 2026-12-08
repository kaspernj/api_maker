// @ts-check
/* eslint-disable react/jsx-filename-extension */
import React, {act} from "react"
import {createRoot} from "react-dom/client"
import {jest} from "@jest/globals"

jest.unstable_mockModule("prop-types-exact", () => ({default: (propTypes) => propTypes}))
jest.unstable_mockModule("i18n-on-steroids/build/src/use-i18n.js", () => ({
  default: () => ({t: (key) => key})
}))

global.IS_REACT_ACT_ENVIRONMENT = true

const {FormContext, FormInputs} = await import("formmeld")
const {default: InputsInput} = await import("../src/inputs/input.jsx")

describe("useRetargetedFieldValue", () => {
  let container
  let root

  beforeEach(() => {
    container = document.createElement("div")
    document.body.appendChild(container)
    root = createRoot(container)
  })

  afterEach(() => {
    act(() => root.unmount())
    container.remove()
  })

  it("does not overwrite a user-edited field when the Formmeld form becomes available after mount", () => {
    const form = new FormInputs()
    const tree = (formValue) => (
      <FormContext.Provider value={formValue}>
        <InputsInput defaultValue="Admin" name="user[first_name]" />
      </FormContext.Provider>
    )

    act(() => root.render(tree(null)))
    const input = container.querySelector("input")

    act(() => {
      input.value = "Donald"
      input.dispatchEvent(new Event("input", {bubbles: true}))
    })

    // The form only becomes available after the field has already mounted and
    // been edited by the user; re-binding the same field must not clobber it.
    act(() => root.render(tree(form)))

    expect(input.value).toBe("Donald")
  })
})
