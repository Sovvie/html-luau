# Router

A hierarchical, reactive UI navigation library for Roblox. Router manages screen transitions, modal layers, and nested navigation trees through a declarative path-based API, with first-class reactive state via Stream and automatic resource management via Butler.

---

## Table of Contents

1. [Core Concepts](#core-concepts)
2. [Quick Start](#quick-start)
3. [API Reference](#api-reference)
   - [Router.new](#routernew)
   - [router:create](#routercreate)
   - [router:component](#routercomponent)
   - [router:push](#routerpush)
   - [router:pop](#routerpop)
   - [router:deactivate](#routerdeactivate)
   - [router:setParams](#routersetparams)
   - [router:getParent](#routergetparent)
   - [router:getCurrentPath](#routergetcurrentpath)
   - [router:getBasePath](#routergetbasepath)
   - [router:getState](#routergetstate)
   - [router:destroy](#routerdestroy)
   - [Sub-Router Properties](#sub-router-properties)
   - [ComponentHandle](#componenthandle)
   - [Request](#request)
   - [Router.State](#routerstate)
4. [Reactive Streams](#reactive-streams)
5. [Component Lifecycle](#component-lifecycle)
6. [Hierarchy Traversal](#hierarchy-traversal)
7. [Patterns and Recipes](#patterns-and-recipes)
   - [Basic Screen Navigation](#basic-screen-navigation)
   - [Passing and Updating Params](#passing-and-updating-params)
   - [Nested Sub-Routers](#nested-sub-routers)
   - [Modal and Popup Stacks](#modal-and-popup-stacks)
   - [Spawning Popups from Popups](#spawning-popups-from-popups)
   - [Binding Visibility to isActive](#binding-visibility-to-isactive)
   - [Listening to Path Changes](#listening-to-path-changes)
   - [Cross-Level Param Updates](#cross-level-param-updates)
   - [Cleanup with Butler](#cleanup-with-butler)
8. [File-Per-Route Architecture](#file-per-route-architecture)
9. [Lifecycle Diagram](#lifecycle-diagram)

---

## Core Concepts

**Router** treats your game UI as a tree of named paths, identical in spirit to a URL router in a web application.

| Concept | Description |
|---|---|
| **Route** | A named path segment (e.g. `/home`, `/shop`). Has `onOpen`/`onClose` lifecycle callbacks. Returns a sub-router for deeper nesting. |
| **Component** | An ephemeral overlay (popup, modal, toast) pushed on top of the current route. Components stack; routes replace each other. |
| **Sub-Router** | The object returned by `router:create(path)`. Owns its own routes and components beneath it. |
| **Stream** | A reactive value that fires listeners when it changes. Used to bind navigation state to UI. |
| **Butler** | A cleanup container. Every component receives one; add connections, instances, and streams to it and they are all destroyed automatically when the component closes. |

---

## Quick Start

```lua
-- StarterPlayerScripts/UIController.client.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Router = require(ReplicatedStorage.Packages.Router)
local Stream = require(ReplicatedStorage.Packages.Stream)

local router = Router.new()

-- Declare routes
local home     = router:create("/home")
local shop     = router:create("/shop")
local settings = router:create("/settings")

-- Declare an overlay component
router:component("confirm")
    :onOpen(function(req)
        local butler = req.handle.butler
        local frame = showConfirmDialog(req.params.message)

        -- All cleanup tracked automatically
        butler:Add(frame)
        butler:Add(yesButton.Activated:Connect(function()
            req.router:pop()
        end))
    end)
    :onClose(function(req)
        -- Butler already destroyed the frame and connection by now
    end)

-- Wire up screen visibility
home:onOpen(function(req)
    homeScreen.Visible = true
end)
home:onClose(function(req)
    homeScreen.Visible = false
end)

-- Navigate
router:push("/home")
```

---

## API Reference

### Router.new

```lua
local router = Router.new()
```

Creates a new root router instance. The root router has no parent, `.parent` and `.root` are both `nil`.

---

### router:create

```lua
local subRouter = router:create(path: string)
```

Declares a route at the given path and returns a **sub-router** for that route. The path is automatically normalized (`"home"` and `"/home"` are identical).

The sub-router exposes:
- `subRouter.name` -- the normalized path segment, e.g. `"/home"`
- `subRouter.parent` -- the router that created this sub-router
- `subRouter.root` -- the top-level root router
- `subRouter.state` -- read-only `Stream` of the route state string
- `subRouter.params` -- read-only `Stream` of the active params table
- `subRouter.isActive` -- read-only `Stream<boolean>` that is `true` when state is `Open`

Chain `:onOpen` / `:onClose` callbacks on the returned sub-router:

```lua
local home = router:create("/home")

home:onOpen(function(req)
    homeScreen.Visible = true
end)

home:onClose(function(req)
    homeScreen.Visible = false
end)
```

---

### router:component

```lua
router:component(name: string)
    :onOpen(function(req: Request) ... end)
    :onClose(function(req: Request) ... end)
```

Declares a reusable component (popup, modal, toast). Components are pushed on top of the current route and can stack. Unlike routes, they do not replace each other.

`req.handle` is a `ComponentHandle` -- see [ComponentHandle](#componenthandle).

---

### router:push

```lua
-- Navigate to a route
router:push("/home")
router:push("/shop", { category = "hats" })

-- Push a component (returns a ComponentHandle)
local handle = router:push("confirm", { message = "Delete item?" })
```

For **routes**: closes the current route (firing `onClose`), opens the target route (firing `onOpen`). All active components are closed first.

For **components**: pushes the named component onto the component stack. Returns a `ComponentHandle`. If the top-of-stack component has the same name, returns the existing handle and does nothing.

---

### router:pop

```lua
router:pop()
```

If components are on the stack, closes the top-most one. Otherwise, deactivates the current route.

---

### router:deactivate

```lua
router:deactivate(toPath: string?)
```

Closes all components and deactivates the current route, optionally passing a target path to the `onClose` callbacks as `req.to`.

Used internally when switching routes; also useful to reset a sub-tree.

---

### router:setParams

```lua
subRouter:setParams({ tab = "featured" })
```

Updates the params of this sub-router's parent route without triggering a navigation. Fires `subRouter.params` and the parent router's `currentParams` stream.

Guards:
- Called on the root router: warns, no-op.
- Called when the route is not `Open` or `Opening`: warns, no-op.

---

### router:getParent

```lua
local parent = subRouter:getParent()          -- immediate parent
local ancestor = subRouter:getParent("home")  -- search by route name
```

Two modes:
- **No argument**: returns `.parent` directly.
- **String argument**: walks up the `.parent` chain, comparing `.name` to the normalized target. Returns the first match or `nil` with a warning.

Prefer named lookup over chained `.parent.parent` access -- it is resilient to hierarchy changes.

---

### router:getCurrentPath

```lua
local path: string? = router:getCurrentPath()
```

Returns the deepest active full path string, resolving through sub-routers and the component stack. Returns `nil` when nothing is active.

---

### router:getBasePath

```lua
local base: string = router:getBasePath()
```

Returns this router's base path prefix. Empty string `""` for the root router.

---

### router:getState

```lua
local state: string = router:getState("/shop")
-- "Opening" | "Open" | "Closing" | "Closed"
```

Returns the current `Router.State` string for the named route. Returns `Closed` if the route does not exist.

---

### router:destroy

```lua
router:destroy()
```

Fully tears down the router and all descendants:
1. Deactivates the current route (fires `onClose`, closes all components via their Butler).
2. Destroys all reactive streams (`state`, `params`, `isActive`, `currentPath`, `currentRoute`, `currentParams`).
3. Recursively calls `destroy()` on all sub-routers.
4. Clears all internal tables.

---

### Sub-Router Properties

| Property | Type | Description |
|---|---|---|
| `.name` | `string?` | Normalized route segment, e.g. `"/home"`. `nil` on root. |
| `.parent` | `router?` | The router that owns this sub-router. `nil` on root. |
| `.root` | `router?` | The top-level root router. `nil` on root. |
| `.state` | `Stream<string>` | Reactive route state (`"Closed"` / `"Opening"` / `"Open"` / `"Closing"`). |
| `.params` | `Stream<{[string]:any}?>` | Reactive active params table. `nil` when closed. |
| `.isActive` | `Stream<boolean>` | `true` when state is `Open`. |

---

### ComponentHandle

Returned by `router:push(componentName, params)`. Also available as `req.handle` inside component callbacks.

| Member | Type | Description |
|---|---|---|
| `.router` | `router` | The owning router (full API available). |
| `.butler` | `Butler` | Cleanup container for this component's lifetime. |
| `.params` | `Stream<{[string]:any}?>` | Reactive params for this component instance. |
| `:setParams(p)` | `method` | Update params; fires `.params` stream. No-op if destroyed. |
| `:Destroy()` | `method` | Close this component cleanly. Idempotent. |

`handle:Destroy()` sequence:
1. Marks the handle as destroyed (subsequent calls are no-ops).
2. Removes the entry from the component stack.
3. Calls `butler:Destroy()` -- cleans all user-added tasks.
4. Fires `onClose` callback.
5. Destroys the handle's internal param streams.
6. Syncs router streams.

---

### Request

Passed to every `onOpen` and `onClose` callback.

| Field | Type | Description |
|---|---|---|
| `.path` | `string` | Full path of the route or component. |
| `.from` | `string?` | Full path navigated from. `nil` if this is the first activation. |
| `.to` | `string?` | Full path being navigated to (in `onClose`). `nil` on `pop()`. |
| `.state` | `string` | `Router.State` at the time of the callback. |
| `.params` | `{[string]:any}?` | Params passed to `push`. |
| `.router` | `router` | The router that owns this route or component. |
| `.handle` | `ComponentHandle?` | Present for component callbacks. `nil` for route callbacks. |

---

### Router.State

```lua
Router.State.Opening  -- "Opening"
Router.State.Open     -- "Open"
Router.State.Closing  -- "Closing"
Router.State.Closed   -- "Closed"
```

---

## Reactive Streams

Every router instance exposes three router-level streams:

```lua
router.currentPath    -- Stream<string?> -- deepest active path
router.currentRoute   -- Stream<string?> -- active top-level route name
router.currentParams  -- Stream<{[string]:any}?> -- active top-level route params
```

Every sub-router exposes three route-level streams:

```lua
subRouter.state     -- Stream<string>   -- route state string
subRouter.params    -- Stream<table?>   -- active params
subRouter.isActive  -- Stream<boolean>  -- true when Open
```

Use `Stream.Listen` to subscribe, or `Stream.Bind` to drive UI properties declaratively.

```lua
-- Listen to navigation changes
Stream.Listen(router.currentPath, function(old, new)
    print("Navigated:", old, "->", new)
end)

-- Bind a frame's Visible to whether /shop is active
Stream.Bind(shopFrame)({
    Visible = shop.isActive,
})

-- React to param changes on /shop
Stream.Listen(shop.params, function(_, p)
    if p then
        categoryLabel.Text = p.category or "All"
    end
end)
```

> Streams returned by Router are read-only `Stream.Computed` wrappers. Calling `:Set()` on them will error. Use `router:setParams()` or `router:push()` to mutate state.

---

## Component Lifecycle

```
router:push("confirm", params)
    |
    v
ComponentHandle created
Butler created
Entry inserted into component stack
onOpen callback fires (req.handle, req.router, req.params)
    |
    |-- user code runs, adds tasks to butler
    |
    v
handle:Destroy() OR router:pop() OR router:push("/newRoute")
    |
    v
butler:Destroy()  -- cleans all user tasks
onClose callback fires
handle param streams destroyed
Entry removed from stack
router streams synced
```

A component that has been pushed but not yet destroyed is still accessible via the returned handle. Calling `:Destroy()` more than once is safe -- the `_destroyed` flag makes it a no-op.

---

## Hierarchy Traversal

Sub-routers form a linked chain. Every sub-router carries references to its neighbors:

```
root                          (.parent = nil, .root = nil)
  └── /home                  (.parent = root, .root = root)
        └── /profile         (.parent = homeRouter, .root = root)
              └── /edit      (.parent = profileRouter, .root = root)
```

Access from any depth:

```lua
-- editRouter is the sub-router for /edit

-- Immediate parent (/home/profile)
editRouter:getParent()
editRouter.parent  -- equivalent

-- Named ancestor search (/home)
editRouter:getParent("home")

-- Root (for top-level navigation)
editRouter.root:push("/settings")
```

---

## Patterns and Recipes

### Basic Screen Navigation

```lua
local router = Router.new()
local home  = router:create("/home")
local shop  = router:create("/shop")

home:onOpen(function(req)
    homeScreen.Visible = true
end)
home:onClose(function(req)
    homeScreen.Visible = false
end)

shop:onOpen(function(req)
    shopScreen.Visible = true
end)
shop:onClose(function(req)
    shopScreen.Visible = false
end)

-- Navigate
homeButton.Activated:Connect(function()
    router:push("/home")
end)
shopButton.Activated:Connect(function()
    router:push("/shop")
end)
```

---

### Passing and Updating Params

```lua
local shop = router:create("/shop")

shop:onOpen(function(req)
    shopScreen.Visible = true
    categoryLabel.Text = req.params and req.params.category or "All"
end)

-- Navigate with params
router:push("/shop", { category = "Hats" })

-- Update params without re-navigating
shop:setParams({ category = "Balloons" })

-- React reactively
Stream.Listen(shop.params, function(_, p)
    if p then
        categoryLabel.Text = p.category or "All"
    end
end)
```

---

### Nested Sub-Routers

Sub-routers are the mechanism for nested UI sections, such as a settings screen with tabs.

```lua
-- Root-level
local router   = Router.new()
local settings = router:create("/settings")

-- Nested tabs under /settings
local tabGeneral    = settings:create("/general")
local tabGraphics   = settings:create("/graphics")
local tabControls   = settings:create("/controls")

settings:onOpen(function(req)
    settingsScreen.Visible = true
    settings:push("/general")  -- open default tab
end)
settings:onClose(function(req)
    settingsScreen.Visible = false
end)

tabGeneral:onOpen(function(req)
    generalTab.Visible = true
end)
tabGeneral:onClose(function(req)
    generalTab.Visible = false
end)

-- Navigate to settings, which opens the general tab automatically
router:push("/settings")

-- Switch tabs without leaving settings
settings:push("/graphics")
```

---

### Modal and Popup Stacks

Components stack on top of the current route. Each push returns a handle.

```lua
router:component("itemInspect")
    :onOpen(function(req)
        local butler = req.handle.butler
        local frame = createInspectFrame(req.params.itemId)
        butler:Add(frame)  -- destroyed when component closes

        butler:Add(closeButton.Activated:Connect(function()
            req.handle:Destroy()
        end))
    end)

-- Open the popup (handle lets you close it externally too)
local handle = router:push("itemInspect", { itemId = "sword_01" })

-- Close it from anywhere
handle:Destroy()
```

---

### Spawning Popups from Popups

Components can push further components via `req.router`. The Butler on the parent component automatically destroys the child handle when the parent closes.

```lua
router:component("confirm")
    :onOpen(function(req)
        local butler = req.handle.butler

        butler:Add(yesButton.Activated:Connect(function()
            -- spawn another popup on top
            local childHandle = req.router:push("confirmFinal", {
                message = "Are you absolutely sure?",
            })
            -- track it -- destroyed if confirm closes first
            butler:Add(childHandle)
        end))

        butler:Add(noButton.Activated:Connect(function()
            req.handle:Destroy()
        end))
    end)

router:component("confirmFinal")
    :onOpen(function(req)
        local butler = req.handle.butler

        butler:Add(yesButton.Activated:Connect(function()
            -- navigate to root from deep inside a popup chain
            req.router.root:push("/home")
        end))

        butler:Add(noButton.Activated:Connect(function()
            req.handle:Destroy()
        end))
    end)
```

---

### Binding Visibility to isActive

`subRouter.isActive` is a `Stream<boolean>` that is `true` whenever the route is `Open`. Use `Stream.Bind` to drive UI properties directly without any callbacks.

```lua
local home = router:create("/home")
local shop = router:create("/shop")

-- Frames are automatically shown/hidden as the active route changes
Stream.Bind(homeFrame)({ Visible = home.isActive })
Stream.Bind(shopFrame)({ Visible = shop.isActive })

-- Works for any property -- e.g. an indicator dot on a nav tab
Stream.Bind(shopTabDot)({ Visible = shop.isActive })
```

---

### Listening to Path Changes

Useful for analytics, breadcrumbs, or debugging.

```lua
Stream.Listen(router.currentPath, function(oldPath, newPath)
    AnalyticsService:LogScreenView(newPath)
end)

Stream.Listen(router.currentRoute, function(_, routeName)
    print("Active route:", routeName)
end)
```

---

### Cross-Level Param Updates

A deeply nested route or component can update params of any ancestor without causing a re-navigation.

```lua
-- Given: root > /home > /profile

-- From a component inside /profile, update /home's params
req.router:getParent("home"):setParams({ highlightUserId = 123 })

-- React at the /home level
Stream.Listen(home.params, function(_, p)
    if p and p.highlightUserId then
        highlightUser(p.highlightUserId)
    end
end)
```

---

### Cleanup with Butler

Every `ComponentHandle` carries a `Butler` instance. Anything added to the Butler is destroyed in the exact same order it was added, as soon as the component closes -- whether that close was triggered by `handle:Destroy()`, `router:pop()`, or a route change.

Things Butler can clean:
- `RBXScriptConnection` -- disconnected
- `Instance` -- destroyed
- `function` -- called
- Any table with a `Destroy` or `Disconnect` method
- `Stream` objects (via `Destroy`)
- Other `ComponentHandle` objects (child popups)

```lua
router:component("shopPopup")
    :onOpen(function(req)
        local butler = req.handle.butler

        -- Roblox connection
        butler:Add(someSignal:Connect(handler))

        -- Instance
        butler:Add(Stream.New("Frame", screenGui)(frameProps))

        -- Stream listener
        butler:Add(Stream.Listen(shop.params, function(_, p)
            updateDisplay(p)
        end))

        -- Child component -- destroyed with parent if still open
        local childHandle = req.router:push("tooltip", {})
        butler:Add(childHandle)
    end)
```

---

## File-Per-Route Architecture

For larger games, each route lives in its own `ModuleScript`. The root script creates the router, builds the tree, then passes sub-routers into their respective module.

```
UIController.client.luau   -- root: creates router, wires routes
Routes/
    HomeRoute.luau
    ShopRoute.luau
    Settings/
        SettingsRoute.luau
        Tabs/
            GeneralTab.luau
            GraphicsTab.luau
```

**UIController.client.luau**

```lua
local Router = require(Packages.Router)

local router   = Router.new()
local home     = router:create("/home")
local shop     = router:create("/shop")
local settings = router:create("/settings")

require(Routes.HomeRoute)(home)
require(Routes.ShopRoute)(shop)
require(Routes.SettingsRoute)(settings)

router:push("/home")
```

**Routes/HomeRoute.luau**

```lua
local Stream = require(Packages.Stream)

return function(home)
    home:onOpen(function(req)
        homeScreen.Visible = true
    end)
    home:onClose(function(req)
        homeScreen.Visible = false
    end)
end
```

**Routes/Settings/SettingsRoute.luau**

```lua
return function(settings)
    local tabGeneral  = settings:create("/general")
    local tabGraphics = settings:create("/graphics")

    require(Tabs.GeneralTab)(tabGeneral)
    require(Tabs.GraphicsTab)(tabGraphics)

    settings:onOpen(function(req)
        settingsScreen.Visible = true
        settings:push("/general")
    end)
    settings:onClose(function(req)
        settingsScreen.Visible = false
    end)

    -- From the graphics tab, navigate to root's /home:
    -- tabGraphics:getParent("settings").root:push("/home")
    -- or more directly:
    -- req.router.root:push("/home")
end
```

---

## Lifecycle Diagram

```
router:push("/shop")
    │
    ├─► closeAllComponents()
    │       └─► closeComponent(entry)     for each stacked component
    │               ├─► butler:Destroy()  all user tasks cleaned
    │               ├─► onClose callback
    │               └─► param streams destroyed
    │
    ├─► deactivateRoute(currentRoute)
    │       ├─► subRouter:deactivate()    recursive
    │       ├─► state = Closing  (_stateStream fires)
    │       ├─► onClose callback
    │       ├─► state = Closed   (_stateStream fires)
    │       └─► activeParams = nil (_paramsStream fires)
    │
    ├─► route.state = Opening  (_stateStream fires)
    ├─► onOpen callback
    ├─► route.state = Open     (_stateStream fires)
    └─► syncRouterStreams()
            ├─► currentPath fires
            ├─► currentRoute fires
            └─► currentParams fires
```