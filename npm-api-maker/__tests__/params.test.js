// @ts-check
import Params from "../build/params.js"
import {digg} from "diggerize"

describe("Params", () => {
  describe("change", () => {
    it("changes the params", () => {
      delete global.location

      global.location = {
        search: "?q[name_cont]=kasper"
      }

      const result = Params.change({q: {s: "name asc"}})

      expect(result).toEqual({
        q: {
          name_cont: "kasper",
          s: "name asc"
        }
      })
    })
  })

  describe("parse", () => {
    it("parses the current path", () => {
      delete global.location

      global.location = {
        search: "?q[name_cont]=kasper"
      }

      const result = Params.parse()

      expect(result).toEqual({
        q: {
          name_cont: "kasper"
        }
      })
    })

    it("keeps a search group deeper than the qs default depth", () => {
      delete global.location

      global.location = {
        search: "?orders_q[g][group][c][rule][a][0s][name]=description&orders_page=1"
      }

      const result = Params.parse()

      expect(digg(result, "orders_q", "g", "group", "c", "rule", "a", "0s", "name")).toEqual("description")
      expect(digg(result, "orders_page")).toEqual("1")
    })
  })
})
