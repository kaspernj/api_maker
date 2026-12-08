// @ts-check
import Routes from "../src/routes.js"

const testRoutes = {
  routes: [
    {"name": "blank", "path": "/blank", "component": "blank"},

    {"name": "root", "path": "", "component": "dashboard"},

    {"name": "new_drink", "path": "/drinks/new", "component": "drinks/edit"},
    {"name": "edit_drink", "path": "/drinks/:id/edit", "component": "drinks/edit"},
    {"name": "drink", "path": "/drinks/:id", "component": "drinks/show"},
    {"name": "drinks", "path": "/drinks", "component": "drinks/index"}
  ]
}
const fakeJsRoutes = {
  blankPath: () => "/blank",
  blankUrl: () => "https://localhost/blank",
  newDrinkPath: () => "/drinks/new",
  newDrinkUrl: () => "/drinks/new",
  editDrinkPath: (drinkId) => `/drinks/${drinkId}/edit`,
  editDrinkUrl: (drinkId, {host = "localhost"} = {}) => `https://${host}/drinks/${drinkId}/edit`,
  drinkPath: (drink) => `/drinks/${drink.id()}`,
  drinkUrl: (drinkId) => `https://localhost/drinks/${drinkId}`,
  drinksPath: () => "/drinks",
  drinksUrl: () => "https://localhost/drinks",
  rootPath: () => "/root",
  rootUrl: () => "https://localhost"
}

const routes = new Routes({
  jsRoutes: fakeJsRoutes,
  routeDefinitions: testRoutes
})

describe("Routes", () => {
  it("generates paths", () => {
    const daRoute = routes.editDrinkPath(5)

    expect(daRoute).toEqual("/drinks/5/edit")
  })

  it("generates urls", () => {
    const daRoute = routes.editDrinkUrl(5)

    expect(daRoute).toEqual("https://localhost/drinks/5/edit")
  })

  it("passes model objects through to generated path helpers", () => {
    expect(routes.drinkPath({id: () => 5})).toEqual("/drinks/5")
  })

  it("passes URL options through to generated URL helpers", () => {
    expect(routes.editDrinkUrl(5, {host: "drinks.example"})).toEqual("https://drinks.example/drinks/5/edit")
  })
})
