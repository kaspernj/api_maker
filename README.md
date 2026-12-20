# ApiMaker

Generates Rails API endpoints and JavaScript API files for Webpack and more by inspecting your models and serializers.

When debugging or implementing changes reveals a reusable lesson, document it before finishing in this README/docs, the relevant Codex skill files, and the applicable `AGENTS.md` files so the workflow improvement is preserved.

If a RuboCop config exists for the Ruby project you are changing, run RuboCop on the changed Ruby files before pushing or opening a PR.

## Installation
Add this line to your application's Gemfile:

```ruby
gem "api_maker", git: "https://github.com/kaspernj/api_maker.git"
```

ApiMaker requires [Shakapacker](https://github.com/shakacode/shakapacker), so make sure you have that set up as well. It also uses an extension called [qs](https://www.npmjs.com/package/qs), that you should add to your packages, but that is probally already there by default.

ApiMaker makes use of [CanCanCan](https://github.com/CanCanCommunity/cancancan) to keep track of what models a given user should have access to. Each resource defines its own abilities under `app/api_maker/resources/user_resource` like this:
```ruby
class Resources::UserResource < Resources::ApplicationResource
  def abilities
    can :update, User if current_user&.admin?
    can :update, User, id: current_user&.id if current_user.present?
    can :read, User
  end
end
```

For a selective grant through a direct `has_many` association, a resource can opt in to an ID subquery:

```ruby
can_with_association_subquery(
  :read, Project, :tasks,
  matching: {assignee_id: current_user.id},
  conditions: {organization_id: current_organization.id}
)
```

`matching` filters the associated records. `conditions` optionally filters the parent record. Both take column values or arrays of column values of the matching database type. An empty match list grants no access. Use an unscoped, non-polymorphic association backed by one foreign key and the parent's primary key. CanCanCan still combines this grant with other rules and uses its normal hash matching for instance checks. Benchmark the query with your data before opting in.

If you want to use the table modules:
```ruby
gem "api_maker_table", git: "https://github.com/kaspernj/api_maker.git"
```

Run this command:
```bash
rails api_maker_table:install:migrations
```

For frontend `ApiMakerTable` date rendering, `defaultDateFormatName` and `defaultDateTimeFormatName` support both i18n format keys and custom formatter callbacks. See `npm-api-maker/README.md` for examples.

Run the migrations
```bash
rails db:migrate
```

Add an `api_maker_args` method to your application controller. This controls what arguments will be passed to the CanCan ability and the serializers:
```ruby
class ApplicationController
private

  def api_maker_args
    @api_maker_args ||= {current_user: current_user}
  end
end
```

Insert this mount into `config/routes.rb`:
```ruby
Rails.application.routes.draw do
  mount ApiMaker::Engine => "/api_maker"
end
```

Make API maker able to listen for location changes by inserting this into your pack:
```js
import history from "shared/history"
import {callbacksHandler} from "on-location-changed/build/callbacks-handler"

callbacksHandler.connectReactRouterHistory(history)
```

Install the ERB loader for Webpack, and make sure it doesn't ignore the `node_modules` folder.

## Resources

ApiMaker will only create models, endpoints and serializers for ActiveRecord models that are defined as resources. So be sure to add resources under `app/api_maker/resources` for your models first. You can add some helper methods if you want to use in your resources like `current_user` and `signed_in_as_admin?`.
```ruby
class Resources::ApplicationResource < ApiMaker::BaseResource
  def current_user
    args&.dig(:current_user)
  end

  def signed_in_as_admin?
    current_user&.role == "admin"
  end
end
```

```ruby
class Resources::UserResources < Resources::ApplicationResource
  attributes :id, :email, :custom_attribute
  attributes :calculated_attribute, selected_by_default: false
  attributes :secret_attribute, if: :signed_in_as_admin?
  attributes :seconds_left, jsdoc_type: "number | null"
  collection_commands :count_users
  member_commands :calculate_age
  relationships :account, :tasks

  def custom_attribute
    "Hello world! Current user is: #{args.fetch(:current_user).email}"
  end
end
```

You should also create an application command here: `app/api_maker/commands/application_command` with content like this:
```ruby
class Commands::ApplicationCommand < ApiMaker::BaseCommand
end
```

Add this to your application model:
```ruby
class ApplicationRecord < ActiveRecord::Base
  include ApiMaker::ModelExtensions
end
```

ApiMaker uses that to keep track of what attributes, relationships and commands you want exposed through the API.

If you want to be able to create and update models, then you should go into each resource and create a params method to define, which attributes can be written on each model like this:
```ruby
class Resources::TaskResource < ApiMaker::ModelController
  def permitted_params(arg)
    arg.params.require(:project).permit(:name)
  end
end
```

### I18n

Start by adding i18n-on-steroids to your project:
```bash
yarn add i18n-on-steroids
```

Create a I18n object you want to use throughout your project (app/javascript/i18n.js):
```js
import I18nOnSteroids from "i18n-on-steroids"

const i18n = new I18nOnSteroids()

i18n.setLocale("en")

export default i18n
```

You can import it globally through the provide plugin in Webpack and then use translations like this:
```js
i18n.t("js.some.key") //=> Key
```

### Routes

Configure JS routes in `config/js_routes.rb`:
```ruby
JsRoutes.setup do |config|
  config.camel_case = true
  config.url_links = true
end
```

Define route definitions that can be read by both Rails and JS like this in `app/javascript/route-definitions.json`:
```json
{
  "routes": [
    {"name": "new_session", "path": "/sessions/new", "component": "sessions/new"},
    {"name": "root", "path": "/", "component": "sessions/new"}
  ]
}
```

Define a file for `js-routes` in `app/javascript/js-routes.js.erb` that will automatically update if the routes or the definitions are changed:
```js
/* rails-erb-loader-dependencies ../config/routes.rb ./javascript/route-definitions.json */

const routes = {};

<%= JsRoutes.generate(namespace: "Namespace") %>
```

Install the route definitions in the Rails routes like this in `config/routes.rb`:
```ruby
Rails.application.routes.draw do
  route_definitions = JSON.parse(File.read(Rails.root.join("app/javascript/nemoa/route-definitions.json")))
  ApiMaker::ResourceRouting.install_resource_routes(self, layout: "nemoa", route_definitions: route_definitions)
end
```

Define a routes file for your project (or multiple) in `app/javascript/routes.js`:
```js
import jsRoutes from "js-routes"
import Routes from "@kaspernj/api-maker/build/routes"
import routeDefinitions from "route-definitions.json"

const routes = new Routes({jsRoutes, routeDefinitions})

export default routes
```

You can use your Rails routes like this:
```js
import Routes from "routes"

Routes.userPath(user.id()) //=> /users/4
```

### Super Admin

The Super Admin edit page supports both controlled and uncontrolled custom inputs via the `edit.attributes[].content` callback. When using uncontrolled inputs, rely on `defaultValue` and call `onChangeValue` so the `<Form>` can capture changes.

```jsx
import React from "react"
import {Text, TextInput, View} from "react-native"

export default {
  edit: {
    attributes: [
      {
        attribute: "liquidRule",
        content: ({defaultValue, inputProps, onChangeValue}) => (
          <View>
            <Text>Liquid rule</Text>
            <TextInput
              dataSet={{id: inputProps.id}}
              defaultValue={defaultValue}
              onChangeText={onChangeValue}
            />
          </View>
        )
      }
    ]
  }
}
```

If you prefer controlled inputs, use the `value` argument instead of `defaultValue`.

### ActionCable

ApiMaker can run commands, services, and model subscriptions over your app's existing ActionCable connection. The setup has three parts: your `Connection` identifies the current user, your `Channel` inherits from `ApiMaker::Channel` so `current_user` / `current_ability` / `api_maker_args` stay in sync with the user on the connection, and the frontend opts into websocket-transported requests.

#### Connection

`ApplicationCable::Connection` authenticates the websocket upgrade and exposes `current_user` via `identified_by`. Because the websocket handshake only happens once per connection, `find_verified_user` is typically fed from the same signed cookies your HTTP sign-in flow writes (see the "Sign-in across HTTP and websocket" section below):

```rb
class ApplicationCable::Connection < ActionCable::Connection::Base
  identified_by :current_user

  def connect
    self.current_user = find_verified_user
  end

private

  def find_verified_user
    verified_user = User.find_by(id: cookies.signed["user.id"])

    if verified_user && cookies.signed["user.expires_at"] > Time.zone.now
      verified_user
    else
      reject_unauthorized_connection
    end
  end
end
```

#### Channel

Inherit from `ApiMaker::Channel`. It wires up `current_user`, `current_ability`, `api_maker_args`, and the session-shadow store for you — don't reimplement them, just extend. Adding per-request state (time zones, SQL session variables, audit context) goes through an optional `with_request_context` hook that ApiMaker calls once per command:

```rb
class ApplicationCable::Channel < ApiMaker::Channel
  def with_request_context(api_maker_args:, &)
    # Force the channel to re-read the current user from the connection's
    # in-memory warden proxy before each command. Critical when a user signs in
    # mid-connection over HTTP — `Devise::PersistSession` running on this
    # cable updates `warden.user(:user)` but not the session store captured at
    # upgrade, so reading `warden.session_serializer` would clobber a valid
    # signed-in user with nil. `sync_api_maker_current_user!` does the right
    # read for you.
    sync_api_maker_current_user!

    yield
  end
end
```

If your resource abilities rely on `current_user` being set inside `api_maker_args` (via `resource.current_user`), the inherited `ApiMaker::Channel#current_ability` already passes it through correctly. You only need a custom `with_request_context` when you have additional per-command state (SQL vars, time zone, audit trail, etc.) to set up around each command.

#### Sending commands over the websocket

To route ApiMaker model queries, services, and commands through the cable instead of the HTTP `/api_maker/commands` endpoint, enable websocket requests in the frontend config once during app bootstrap:

```js
import ApiMakerConfig from "@kaspernj/api-maker/build/config.js"

ApiMakerConfig.setWebsocketRequests(true)
```

From that point onward, any `Model.ransack(...).toArray()`, `Model.ransack(...).first()`, `useCollection(...)`, `useModel(...)`, and `Services.current().sendRequest(...)` call will go over ActionCable and be handled by `ApiMaker::RequestsChannel`. Requests that must set a cookie — sign-in, sign-out, session persistence — still force HTTP internally (`{forceHttp: true}`) because ActionCable has no response headers to carry `Set-Cookie` on.

Model event subscriptions (`useCollection`, `useModel`, create/update/destroy listeners) always go through `ApiMaker::SubscriptionsChannel`, regardless of `setWebsocketRequests`.

#### Sign-in across HTTP and websocket

The non-obvious case is signing in while an ActionCable connection is already open. The flow:

1. The frontend calls `Devise.signIn`. This POSTs over HTTP (the server needs `Set-Cookie` headers), and Devise sets the session cookie plus any signed cookies your `Warden::Manager.after_set_user` hook writes.
2. `Devise.signIn` then sends `Devise::PersistSession` over the **existing** cable so the backend can sync the connection's identity to the new user. On the server, that command resolves the new user from the shadow session token and calls `controller.sign_in(user)` inside `ApiMaker::ActionCableRequestContext`, which invokes `warden.set_user` and `update_api_maker_current_user!` — updating warden's in-memory proxy, the channel's cached `@current_user`, and `connection.current_user` (the `identified_by` slot).
3. The next websocket command runs with `current_user` set to the signed-in user.

What can trip this up in your channel:

- Overriding `current_user` to re-read from `warden.session_serializer.fetch(:user)` or `env["rack.session"]`. The rack session captured at cable upgrade is not refreshed when the HTTP sign-in happens later, so you'll read nil and wipe a valid signed-in user. Always read from `warden.user(:user)` (the in-memory proxy) if you must read from warden directly — or, better, just call `sync_api_maker_current_user!` and let ApiMaker do it.
- Forgetting to send `Devise.signIn`'s second-half `PersistSession` and instead doing your own HTTP sign-in endpoint. Use `Devise.signIn` (or, for impersonation, `Devise.persistSession` followed by `resetRealtimeRuntimeState()` to tear down and reopen the cable with the new cookies).

#### Session shadow middleware

ApiMaker automatically installs `ApiMaker::SessionShadowMiddleware` so websocket-side session changes become visible to later HTTP requests and vice versa. You don't need to mount it yourself — the railtie does it during Rails boot.

## Usage

### Generating frontend models to multiple apps

If multiple frontend apps should share generated models, set `API_MAKER_FRONTEND_MODELS_PATHS` to a path-separated list (using `:` on macOS/Linux):

```sh
API_MAKER_FRONTEND_MODELS_PATHS="app/javascript/models:../admin-app/app/javascript/models" bundle exec rails runner 'ApiMaker::GenerateFrontendModels.execute!'
```

If `API_MAKER_FRONTEND_MODELS_PATHS` is not set, generation keeps the previous behavior and writes to the default path (or the explicit `path:` argument when provided).

### Creating a new model from JavaScript

```js
import {Task} from "models.js"

const task = new Task()
task.assignAttributes({name: "New task"})

try {
 await task.create()
 console.log(`Task was created with ID: ${task.id()}`)
} catch (error) {
  console.log("Task wasnt created")
}
```

### Finding an existing model

```js
const task = await Task.find(5)

console.log(`Task found: ${task.name()}`)
```

### Updating a model

```js
task.assignAttributes({name: "New name"})

try {
  await task.save()

  console.log(`Task was updated and name is now: ${task.name()}`)
} catch (error) {
  console.log("Task wasnt updated")
}
```

```js
try {
  await task.update({name: "New name"})

  console.log(`Task was updated and name is now: ${task.name()}`)
} catch (error) {
  console.log("Task wasnt updated")
}
```

### Deleting a model

```js
try {
  await task.destroy()

  console.log("Task was destroyed")
} catch (error) {
  console.log("Task wasnt destroyed")
}
```

### Preloading models

```js
const tasks = await Task.ransack().preload("project.customer").toArray()

for (const task of tasks) {
  console.log(`Project of task ${task.id()}: ${task.project().name()}`)
  console.log(`Customer of task ${task.id()}: ${task.project().customer().name()}`)
}
```

### Query models

API maker uses [Ransack](https://github.com/activerecord-hackery/ransack) to expose a huge amount of options to query data.

```js
const = tasks = await Task.ransack({name_cont: "something"}).toArray()

console.log(`Found: ${tasks.length} tasks`)
```

Distinct:
```js
const tasks = await Task.ransack({relationships_something_eq: "something"}).distinct().toArray()
```

### Selecting only specific attributes

```js
const tasks = await Task.ransack().select({Task: ["id", "name"]}).toArray()
```

### Sorting models

```js
Task.ransack({s: "id desc"})
```

### Attributes

Each attribute is defined as a method on each model. So if you have an attribute called `name` on the `Task`-model, then it be read by doing this: `task.name()`.

### Prop types validation

You can validate model types and loaded attributes like this:

```js
import ModelPropType from "@kaspernj/api-maker/build/model-prop-type"

class MyComponent extends React.Component {
  static propTypes = {
    task: ModelPropType.ofModel(Task).withLoadedAttributes(["id", "name", "updatedAt"]).isRequired
  }
}
```

Or if it isn't required:
```js
class MyComponent extends React.Component {
  static propTypes = {
    task: ModelPropType.ofModel(Task).withLoadedAttributes(["id", "name", "updatedAt"]).isNotRequired
  }
}
```

You can also validate loaded abilities like this:
```js
class MyComponent extends React.Component {
  static propTypes = {
    task: ModelPropType.ofModel(Task).withLoadedAbilities(["destroy", "edit"]).isNotRequired
  }
}
```

It is possible to validate on nested preloaded associations recursively as well:
```js
class MyComponent extends React.Component {
  static propTypes = {
    task: ModelPropType.ofModel(Task)
      .withLoadedAssociation("project")
        .withLoadedAttributes(["name"]) // Validates that the attribute 'name' is loaded on the association called 'project'
        .withLoadedAssociation("account")
          .withLoadedAttributes(["name"]) // Validates that the attribute 'name' is loaded on the association called 'account' through 'project'
          .previous()
        .previous()
      .isRequired
  }
}
```

### Relationships

#### Has many

A `has many` relationship will return a collection the queries the sub models.

```js
const tasks = await project.tasks().toArray()

console.log(`Project ${project.id()} has ${tasks.length} tasks`)

for(const key in tasks) {
  const task = tasks[key]
  console.log(`Task ${task.id()} is named: ${task.name()}`)
}
```

#### Belongs to

A `belongs to` relationship will return a promise that will get that model:

```js
const project = await task.project()

console.log(`Task ${task.id()} belongs to a project called: ${project.name()}`)
```

#### Has one

A `has one` relationship will also return a promise that will get that model like a `belongs to` relationship.

#### Getting the current user

First include this in your layout, so JS can know which user is signed in:
```erb
<body>
  <%= render "/api_maker/data" %>
```

Register the scope once in the app's shared Devise module. Passing the frontend
model class gives the returned `current` accessor the type `User | null`.

```js
import Devise from "@kaspernj/api-maker/build/devise.js"
import User from "models/user.js"

export const {current: currentUser, isSignedIn: isUserSignedIn} = Devise.addUserScope("user", {}, User)
```

Import `currentUser` and `isUserSignedIn` from that shared module. The legacy
`Devise.currentUser()` and `Devise.isUserSignedIn()` helpers are still installed
by registration.

## Events from the backend

### Custom events

Add the relevant access to your resource:

```ruby
class Resources::UserResource < ApplicationAbility
  def abilities
    can :event_new_message, User, id: 5
  end
end
```

Send an event from Ruby:
```ruby
user = User.find(5)
user.api_maker_event("new_message", message: "Hello world")
```

Receive the event in JavaScript:
```js
const user = await User.find(5)
user.connect("new_message", args => {
  console.log(`New message: ${args.message}`)
})
```

For React/ShapeComponent UI code, prefer ApiMaker hooks (especially `useModelEvent`) over manual `ModelEvents.connect(...)` calls, because hooks manage subscribe/unsubscribe automatically:

```js
import useModelEvent from "@kaspernj/api-maker/build/use-model-event.js"

useModelEvent(user, "new_message", ({args}) => {
  console.log(`New message: ${args.message}`)
})
```

Or you can receive the event in React:
```jsx
<EventConnection event="new_message" model={user} onCall={args => this.onNewMessage(args)} />
```

### Update models

Add this to your abilities:
```ruby
class ApiMakerAbility < ApplicationAbility
  def initialize(args:)
    can [:create_events, :destroy_events, :update_events], User, id: 5
  end
end
```

Add this to the model you want to broadcast updates:
```ruby
class User < ApplicationRecord
  api_maker_broadcast_creates
  api_maker_broadcast_destroys
  api_maker_broadcast_updates
end
```

```js
const user = await User.find(5)

let subscription = user.connectUpdated(args => {
  console.log(`Model was updated: ${args.model.id()}`)
})
```

Remember to unsubscrube again:
```js
subscription.unsubscribe()
```

You can also use a React component if you use React and dont want to keep track of when to unsubscribe:
```jsx
import useCreatedEvent from "@kaspernj/api-maker/build/use-created-event.js"
import useDestroyedEvent from "@kaspernj/api-maker/build/use-destroyed-event"
import useModelEvent from "@kaspernj/api-maker/build/use-model-event.js"
import useModelClassEvent from "@kaspernj/api-maker/build/use-model-class-event.js"
import useUpdatedEvent from "@kaspernj/api-maker/build/use-updated-event.js"
```

```js
useCreatedEvent(User, this.onUserCreated)
useModelClassEvent(User, "team_synced", this.onTeamSynced)
useModelEvent(user, "team_synced", this.onTeamSynced)
useDestroyedEvent(user, this.onUserDestroyed)
useUpdatedEvent(user, this.onUserUpdated)
```

```js
onUserCreated = (args) => {
  this.s.user = args.model
}

onUserDestroyed = (args) => {
  this.s.user = args.model
}

onUserUpdated = (args) => {
  this.s.user = args.model
}
```

You can also use this React component to show a models attribute with automatic updates:

```jsx
import UpdatedAttribute from "@kaspernj/api-maker/build/updated-attribute"
```

```jsx
<UpdatedAttribute model={user} attribute="email" />
```

You can also use the `EventConnection` React component so you don't need to keep track of your subscription and unsubscribe:
```jsx
import EventConnection from "@kaspernj/api-maker/build/event-connection"
```

```jsx
<EventConnection model={this.state.user} event="eventName" onCall={this.onEvent} />

onEvent = (data) => {
  console.log("Event was called", data)
}
```

### Loading abilities into the frontend from CanCan
```jsx
const tasks = await Task
  .ransack({name_cont: "something"})
  .abilities({
    Task: ["edit"]
  })
  .toArray()

const firstTask = tasks[0]

if (firstTask.can("edit")) {
  console.log(`User can edit task ${task.id()}`)
} else {
  console.log(`User cant edit task ${task.id()}`)
}
```

### Loading static abilities from CanCan

Getting the CanCan instance
```js
import { CanCan } from "api-maker"

const canCan = CanCan.current()
```

Loading a single ability
```js
await canCan.loadAbility("access", "admin")
```

Loading multiple static abilities for a model
```js
await canCan.loadAbilities([
  [Invoice, ["bookBookable", "creditCreditable"]]
])
```

### Resetting cached abilities in CanCan

To avoid doing queries for the same abilities in CanCan over an over they are cached. If some things change it can be necessary to reset those abilities.
```js
await canCan.resetAbilities()
```

## Serializing

### Conditional attributes

This will only include the email for users, if the current user signed in is an admin.

```ruby
class Resources::UserResource < Resources::ApplicationResource
  attributes :id
  attributes :email, if: :signed_in_as_admin?

private

  def signed_in_as_admin?
    args[:current_user]&.admin?
  end
end
```


## Command timeout

Websocket-dispatched commands are guarded by a configurable timeout. When a command exceeds it, the server cancels any in-flight DB work and returns an error payload with `type: :timeout_error`. Default is 60 seconds.

```ruby
ApiMaker::Configuration.configure do |config|
  config.command_timeout = 120 # seconds; 0 or nil disables the timeout
end
```

On top of the Ruby-level watchdog, the timeout is also applied as a session-level statement timeout on the request's connection and reset when the command releases it, so runaway queries abort in-DB:

- **PostgreSQL**: `statement_timeout` (all statements).
- **MariaDB**: `max_statement_time` (all statements).
- **MySQL**: `max_execution_time` (read-only `SELECT` only — writes and DDL only get the Ruby watchdog, since MySQL does not offer a general session-level statement timeout).

The guard runs inside each command's own execution thread (via `ApiMaker::CommandResponse#with_thread`), so the session variable is set on the same connection that issues the command's SQL — including in the default threaded runtime where each command thread checks out its own connection. If a command exceeds the timeout, `ApiMaker::CommandTimeoutError` propagates from its thread through `join_threads` into the channel so the worker aborts instead of continuing to run and apply side effects after the client has already received the timeout response. Detection is per connection pool (cached). Other adapters (e.g. SQLite) only get the Ruby watchdog.

## PostgreSQL JIT control for collection counts

PostgreSQL's `jit` setting controls just-in-time compilation of query plans. For collection counts that carry many authorization EXISTS predicates, compilation can dominate the execution time — in Nemoa's production counters it was attributed about 94% of the runtime of a contacts count, and the same count on fixture data ran in 1,607 ms with 170 compiled functions versus 0.422 ms with JIT off. `ApiMaker::PostgresJitControl` runs opted-in counts with `jit = off`, leaving every other query on its existing execution path.

The control is opt-in and scoped to a model/resource or a single relation:

```ruby
ApiMaker::Configuration.configure do |config|
  # Model scope: every collection count for these models runs with JIT off.
  # Accepts model classes, resource classes, or class-name strings.
  config.postgres_jit_off_models << Contact
end
```

```ruby
# Relation scope: only the counts of this one relation run with JIT off.
Contact.where(...).extending(ApiMaker::PostgresJitControl::Counts)
```

Explicit counts (`count: true`) and the pagination count paths (`meta.count`, `meta.totalCount`, `meta.totalPages`, including the grouped/distinct subquery count) all run under the control. The SQL predicates, the count results, and the page-fetch execution are unchanged.

Semantics:

- While a count runs, `SET LOCAL jit = off` applies within the connection's current transaction — a savepoint inside an outer transaction, or a new transaction when none is open — and the previous value is restored before the block returns or raises. An enclosing transaction keeps its own setting, and pooled connections never see the setting leak.
- The count is planned fresh under the local setting even when the adapter's prepared-statement cache is enabled, so a cached generic plan compiled with JIT on is not reused.
- On adapters that are not PostgreSQL, or on PostgreSQL versions without the `jit` setting (< 13), counts run unchanged.

The PostgreSQL behavior is verified end to end with `ruby-gem/scripts/verify_postgres_jit_control.rb` (run it against a PostgreSQL database you can spare; it needs the `pg` gem and drops its own probe table).

## Reporting errors

Add an intializer with something like this:

```ruby
ApiMaker::Configuration.configure do |config|
  config.on_error do |command:, controller:, error:, response:|
    ExceptionNotifier.notify_exception(error, env: controller&.request&.env)
  end
end
```

Rejected Ransack searches return a per-command `invalid_search_term` error and
do not call `on_error`. To observe those rejections, assign an optional
`on_invalid_search_term` callable:

```ruby
ApiMaker::Configuration.configure do |config|
  config.on_invalid_search_term = ->(command_class:, model_class:, error:) do
    Rails.logger.info("Rejected search: #{command_class} #{model_class} (#{error.class})")
  end
end
```

`model_class` is `nil` for commands without a collection. The callback receives
no command arguments or request object; the exception message may still contain
client input. If the callback raises a `StandardError`, API Maker logs its class
and continues processing the batch.

# Use your own ability class

You can customise the ability object.

Configure API maker to use your own class:
```ruby
ApiMaker::Configuration.configure do |config|
  config.ability_class_name = "MyAbility"
end
```

Then add an ability:
```ruby
class MyAbility < ApiMaker::Ability
  def initialize(args)
    super
    your_custom_code
  end
end
```

## Fast sign-in for Rails system specs

For apps using Devise and Capybara with Selenium, API Maker provides an opt-in
`login_as(user)` helper that writes and verifies the browser's session without
submitting a sign-in form. It rotates the session ID, as Warden does,
so late responses for the old session cannot overwrite the signed-in cookie.

Add `gem "rack_session_access", group: :test` to your Gemfile. In
`config/environments/test.rb`, inside `Rails.application.configure`, add:

```ruby
config.middleware.use ApiMaker::SpecHelper::BrowserSession::Middleware
```

Replace any existing `config.middleware.use RackSessionAccess::Middleware`
line in that environment with the line above. Then in `spec/rails_helper.rb`:

```ruby
RSpec.configure do |config|
  config.include ApiMaker::SpecHelper::BrowserSession, type: :system
end
```

When migrating from Warden's system-spec `login_as`, remove that helper's
inclusion for the examples that should use API Maker's helper. After calling
`login_as(user)`, visit the page under test. `update_rack_session({...})` can
edit other session keys without rotating the session. Use the UI sign-in form
when the sign-in flow is part of the behavior under test.

## Development

The test matrix covers Rails 7 and 8. From `ruby-gem/`, install both appraisal bundles:
```bash
bundle exec appraisal install
```
The Rails 8 bundle uses SQLite 2 and keeps `with_advisory_lock` below version 6 because the dummy app uses SQLite.

TensorBuzz installs both appraisal bundles in its shared setup build. The Ruby
test jobs use the checked-in appraisal gemfiles and inherit the installed
gems. Keep the appraisal gemfiles and lockfiles portable across checkout paths.

Run a spec with all configurations.
```bash
bundle exec appraisal rspec
```

## Test setup
Install gems before running specs:
```bash
cd ruby-gem && bundle install
cd spec/dummy && bundle install
```

Its kinda fucked up to run system specs, but this command should work from the ruby-gem directory:
```bash
rm -rf spec/dummy/public/packs/ && cd spec/dummy/ && bin/shakapacker && cd ../.. && xvfb-run bundle exec appraisal "rails 7" rspec spec/system/api_maker_table/api_maker_table_spec.rb
```

For Firefox system specs, use the headless Firefox path directly instead of wrapping the run in `xvfb-run`:
```bash
SELENIUM_DRIVER=firefox ruby-gem/scripts/run-system-spec.sh spec/system/api_maker_table/api_maker_table_spec.rb
```

Capybara RSpec already resets browser sessions after each example. Do not add extra `Capybara.reset_sessions!` calls in pre-example hooks here; that duplicate browser churn hurts Firefox performance substantially.

## Contributing
Contribution directions go here.

## License
The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

### Controlling session renewal during status checks

Status checks renew sessions by default. To preserve the original inactivity
deadline, set this option in a Rails initializer:

```ruby
ApiMaker::Configuration.configure do |config|
  config.renew_session_on_status = false
end
```

With renewal disabled, foreground, online, wake, and periodic checks use
`GET /api_maker/session_statuses`. The GET returns each Devise scope's sign-in
state and primary key without advancing its activity clock, setting a cookie,
or persisting the shadow session. POST can still issue CSRF credentials without
advancing the inactivity clock in this mode. Rails-rendered pages receive the
policy from API Maker's data partial. Other clients learn it from their first
status POST, which already honors the server setting.

On browser resume and when another tab on the same origin signs out, the
client checks with the server and compares the account identity. Tabs share
only a sign-out signal via browser storage. When browser storage is
unavailable, resume and periodic checks still apply.

To enable periodic checks, call
`SessionStatusUpdater.current().startTimeout(30000)` from the application entry
point. If host middleware authenticates before Rails routing, call
`ApiMaker::SessionStatusRequest.authenticate(request, scope: :user)` in place
of calling Warden directly. The helper applies the status policy before
authentication and preserves ordinary request behavior.
