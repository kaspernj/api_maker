// @ts-check
import {Form, FormContext, FormInputs} from "formmeld"
import {Pressable, TextInput, View} from "react-native"
import React, {useCallback, useRef, useState} from "react"
import InputsInput from "@kaspernj/api-maker/build/inputs/input"
import Layout from "components/layout"
import Text from "@kaspernj/api-maker/build/utils/text"
import memo from "set-state-compare/build/memo.js"

const htmlFormProps = {
  className: "utils-form-html-class",
  "data-html-prop": "true",
  "data-testid": "utils-form-web-form",
  id: "utils-form-html-props"
}

/** Utils form route. */
function RoutesUtilsForm() {
  const formRef = useRef()

  if (!formRef.current) {
    formRef.current = new FormInputs()
  }

  const form = formRef.current
  const [formBound, setFormBound] = useState(false)
  const [submittedValue, setSubmittedValue] = useState("")

  const bindForm = useCallback(() => setFormBound(true), [])

  /** @param {string} value */
  const onChangeText = useCallback((value) => {
    form.setValue("name", value)
  }, [form])

  /** @returns {void} */
  const onSubmit = useCallback(() => {
    const value = form.getValue("name")
    setSubmittedValue(value || "")
  }, [form])

  const firstNameInput = <InputsInput defaultValue="Admin" name="user[first_name]" />
  const lateBoundInput = (
    <FormContext.Provider value={formBound ? form : null}>
      {firstNameInput}
    </FormContext.Provider>
  )

  const bindingLabel = formBound ? "Form bound" : "Bind form"
  const bindingControl = formBound ? (
    <Text testID="utils-form-bound">
      {bindingLabel}
    </Text>
  ) : (
    <Pressable onPress={bindForm} testID="utils-form-bind">
      <Text>
        {bindingLabel}
      </Text>
    </Pressable>
  )

  return (
    <Layout>
      <View testID="utils-form-route">
        <Form
          className="utils-form-should-not-forward"
          form={form}
          htmlFormProps={htmlFormProps}
          onSubmit={onSubmit}
          useHtmlForm
        >
          <TextInput testID="utils-form-input" onChangeText={onChangeText} />
          <input data-testid="utils-form-submit" type="submit" value="Submit" />
        </Form>
        <Text testID="utils-form-submitted-value">
          {submittedValue}
        </Text>
        {lateBoundInput}
        {bindingControl}
      </View>
    </Layout>
  )
}

export default memo(RoutesUtilsForm)
