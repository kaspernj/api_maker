// @ts-check
import parse from "url-parse"
import {parseQueryParams} from "./query-params-parse.js"

/** @typedef {string | number | boolean | null | undefined} HistoryParamValue */
/** @typedef {Record<string, HistoryParamValue>} HistoryParams */

/** Expo router history adapter. */
class HistoryExpo {
  /**
   * @param {string} path
   * @param {...HistoryParams} params
   * @returns {void}
   */
  push(path, ...params) {
    const url = parse(path, {})
    const actualParams = Object.assign({}, params) // eslint-disable-line prefer-object-spread

    if (url.query) {
      Object.assign(actualParams, parseQueryParams(url.query))

      url.set("query", null)
    }

    const actualPath = url.href

    // @ts-expect-error
    router.push({pathname: actualPath, params: actualParams}) // eslint-disable-line no-undef
  }
}

const historyExpo = new HistoryExpo()

export default historyExpo
