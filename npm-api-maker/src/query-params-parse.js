// @ts-check
import qs from "qs"

// A Ransack search group nests eight levels deep
// (`orders_q[g][group][c][rule][a][0s][name]`), and qs stops nesting at its default depth of 5.
// A group truncated there is written back with the leftover brackets as one literal key, so the
// server reads a scalar where Ransack 6 expects a hash and rejects the whole search. Every read of
// the location parses at the same depth, or a write quietly rewrites the query it merged into.
const QUERY_PARAM_DEPTH = 99

/**
 * Parses a query string into the parameters every other query helper works with.
 *
 * @param {string} search Query string, with or without its leading "?".
 * @returns {Record<string, unknown>} The parsed parameters.
 */
const parseQueryParams = (search) => qs.parse(String(search).replace(/^\?/, ""), {depth: QUERY_PARAM_DEPTH}) || {}

export {QUERY_PARAM_DEPTH, parseQueryParams}
