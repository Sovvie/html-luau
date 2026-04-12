--!strict
--!optimize 2

local Stream = require(script.Parent.Stream)
local Butler = require(script.Parent.Butler)

export type Params = { [string]: any }

export type RouterState = "Opening" | "Open" | "Closing" | "Closed"

export type ComponentHandle = {
	router: Router,
	butler: Butler.Butler,
	params: Stream.Stream<Params?>,
	setParams: (self: ComponentHandle, newParams: Params?) -> (),
	Destroy: (self: ComponentHandle) -> (),
}

export type Request = {
	path: string,
	from: Router?,
	to: Router?,
	fromPath: string?,
	toPath: string?,
	butler: Butler.Butler,
	useStore: (self: Request, key: string, callback: (value: any) -> ()) -> (),
	useStream: (self: Request, stream: Stream.Stream<any>, callback: (value: any) -> ()) -> (),
	useEvent: (self: Request, signal: RBXScriptSignal, callback: (...any) -> ()) -> (),
	useInterval: (self: Request, seconds: number, callback: () -> ()) -> (),
	useComputed: (self: Request, callback: () -> any) -> Stream.Stream<any>,
	useComponent: (self: Request, name: string, params: Params?) -> ComponentHandle?,
	push: (self: Request, path: string, params: Params?) -> ComponentHandle?,
	isEntering: boolean,
	isLeaving: boolean,
	state: RouterState,
	params: Params?,
	router: Router,
	handle: ComponentHandle?,
}

export type ComponentBuilder = {
	onOpen: (self: ComponentBuilder, callback: (request: Request) -> ()) -> ComponentBuilder,
	onClose: (self: ComponentBuilder, callback: (request: Request) -> ()) -> ComponentBuilder,
}

export type Router_ = {
	name: string?,
	parent: Router_?,
	root: Router_?,

	currentPath: Stream.Stream<string?>,
	currentRoute: Stream.Stream<string?>,
	currentParams: Stream.Stream<Params?>,

	state: Stream.Stream<RouterState>?,
	params: Stream.Stream<Params?>?,
	isActive: Stream.Stream<boolean>?,

	onOpen: (self: Router_, callback: (request: Request) -> ()) -> Router_,
	onClose: (self: Router_, callback: (request: Request) -> ()) -> Router_,
	create: (self: Router_, path: string) -> Router_,
	component: (self: Router_, name: string) -> ComponentBuilder,
	getParent: (self: Router_, name: string?) -> Router_?,
	defineStore: (self: Router_, defaults: Params) -> (),
	store: (self: Router_, key: string) -> Stream.Stream<any>,
	setStore: (self: Router_, key: string, value: any) -> (),
	getStore: (self: Router_, key: string) -> any,
	setParams: (self: Router_, params: Params?) -> (),
	spawn: (self: Router_, name: string, params: Params?) -> ComponentHandle?,
	push: (self: Router_, path: string, params: Params?) -> ComponentHandle?,
	pop: (self: Router_) -> (),
	deactivate: (self: Router_, toPath: string?, toRouter: Router_?) -> (),
	getCurrentPath: (self: Router_) -> string?,
	getRootRoute: (self: Router_) -> Router_,
	contains: (self: Router_, other: Router_?) -> boolean,
	isDescendantOf: (self: Router_, other: Router_?) -> boolean,
	sharesRoot: (self: Router_, other: Router_?) -> boolean,
	getBasePath: (self: Router_) -> string,
	getState: (self: Router_, path: string) -> RouterState,
	destroy: (self: Router_) -> (),
}

type Router = Router_

type RouteRecord = {
	name: string,
	fullPath: string,
	state: RouterState,
	activeParams: Params?,
	_butler: Butler.Butler?,
	onOpenCallbacks: { (request: Request) -> () },
	onCloseCallbacks: { (request: Request) -> () },
	subRouter: Router_?,
	_stateStream: Stream.Stream<RouterState>,
	_paramsStream: Stream.Stream<Params?>,
	_syncParent: (() -> ())?,
}

type ComponentConfig = {
	name: string,
	onOpenCallbacks: { (request: Request) -> () },
	onCloseCallbacks: { (request: Request) -> () },
}

type ComponentStackEntry = {
	name: string,
	fullPath: string,
	params: Params?,
	handle: ComponentHandle?,
	_destroyed: boolean,
	_paramsValue: Stream.Stream<Params?>?,
	_paramsComputed: Stream.Stream<Params?>?,
}

export type RouterModule = {
	State: {
		Opening: RouterState,
		Open: RouterState,
		Closing: RouterState,
		Closed: RouterState,
	},
	new: (basePath: string?, parentRoute: RouteRecord?) -> Router,
}

local Router: RouterModule = {} :: any

Router.State = table.freeze({
	Opening = "Opening",
	Open    = "Open",
	Closing = "Closing",
	Closed  = "Closed",
}) :: { [string]: RouterState }

local function normalizePath(path: string): string
    if string.byte(path, 1) ~= 47 then
        path = "/" .. path
    end

    if string.find(path, "//", 1, true) then
        path = string.gsub(path, "/+", "/")
    end

    local len: number = #path

    if len > 1 and string.byte(path, len) == 47 then
        path = string.sub(path, 1, len - 1)
    end

    return path
end

local function containsRouter(rootRouter: Router, otherRouter: Router?): boolean
	if not otherRouter then
		return false
	end

	local current: Router? = otherRouter

	while current do
		if current == rootRouter then
			return true
		end

		current = current.parent
	end

	return false
end

local function computeTransitionFlags(
	contextRouter: Router,
	fromRouter: Router?,
	toRouter: Router?
): (boolean, boolean)
	local isEntering: boolean = fromRouter == nil or not containsRouter(contextRouter, fromRouter)
	local isLeaving: boolean  = toRouter == nil or not containsRouter(contextRouter, toRouter)

	return isEntering, isLeaving
end

local function attachRequestHooks(request: Request): Request
	function request.useStream(
		self: Request,
		stream: Stream.Stream<any>,
		callback: (value: any) -> ()
	)
		local disconnect: (() -> ())? = Stream.Listen(stream, function(_, newValue)
			callback(newValue)
		end)

		if disconnect then
			self.butler:Add(disconnect)
		end
	end

	function request.useStore(
		self: Request,
		key: string,
		callback: (value: any) -> ()
	)
		self:useStream(self.router:store(key), callback)
	end

	function request.useComponent(
		self: Request,
		name: string,
		params: Params?
	): ComponentHandle?
		local handle: ComponentHandle? = self.router:spawn(name, params)

		if handle then
			self.butler:Add(handle)
		end

		return handle
	end

	function request.push(
		self: Request,
		path: string,
		params: Params?
	): ComponentHandle?
		local handle: ComponentHandle? = self.router:push(path, params)

		if handle then
			self.butler:Add(handle)
		end

		return handle
	end

	function request.useEvent(
		self: Request,
		signal: RBXScriptSignal,
		callback: (...any) -> ()
	)
		self.butler:Add(signal:Connect(callback))
	end

	function request.useInterval(
		self: Request,
		seconds: number,
		callback: () -> ()
	)
		if seconds <= 0 then
			warn("[Router] useInterval requires seconds > 0")

			return
		end

		local thread = task.spawn(function()
			while true do
				task.wait(seconds)

				callback()
			end
		end)

		self.butler:Add(thread)
	end

	function request.useComputed(
		self: Request,
		callback: () -> any
	): Stream.Stream<any>
		local computed = Stream.Computed(callback)

		self.butler:Add(computed)

		return computed
	end

	return request
end

function Router.new(basePath: string?, parentRoute: RouteRecord?): Router
	local routerInstance: Router = {} :: any

	local _basePath: string = basePath or ""

	local _routes: { [string]: RouteRecord } = {}
	local _components: { [string]: ComponentConfig } = {}
	local _componentStack: { ComponentStackEntry } = {}
	local _spawnedInstances: { ComponentStackEntry } = {}
	local _storeStreams: { [string]: Stream.Stream<any> } = {}

	local _currentRouteName: string? = nil
	local _parentRoute: RouteRecord? = parentRoute

	local _currentPathValue   = Stream.Value(nil :: string?)
	local _currentRouteValue  = Stream.Value(nil :: string?)
	local _currentParamsValue = Stream.Value(nil :: Params?)

	routerInstance.currentPath = Stream.Computed(function(): string?
		return _currentPathValue:Get()
	end)

	routerInstance.currentRoute = Stream.Computed(function()
		return _currentRouteValue:Get()
	end)

	routerInstance.currentParams = Stream.Computed(function(): Params?
		return _currentParamsValue:Get()
	end)

	routerInstance.name   = nil
	routerInstance.parent = nil
	routerInstance.root   = nil

	local function resolveFullPath(path: string): string
		return normalizePath(_basePath .. "/" .. path)
	end

	local function getActiveBasePath(): string
		if _currentRouteName then
			local route: RouteRecord = _routes[_currentRouteName]

			if route then
				return route.fullPath
			end
		end

		return _basePath
	end

	local function buildComponentPath(name: string): string
		local base: string = getActiveBasePath()

		for _, entry: ComponentStackEntry in _componentStack do
			base = base .. "/" .. entry.name
		end

		return normalizePath(base .. "/" .. name)
	end

	local function syncRouterStreams()
		_currentPathValue:Set(routerInstance:getCurrentPath())
		_currentRouteValue:Set(_currentRouteName)

		local currentParams: Params? = nil

		if _currentRouteName then
			local currentRoute: RouteRecord = _routes[_currentRouteName]

			if currentRoute then
				currentParams = currentRoute.activeParams
			end
		end

		_currentParamsValue:Set(currentParams)
	end

	local closeComponent: (entry: ComponentStackEntry, toPath: string?, toRouter: Router?) -> ()
	local closeSpawnedComponent: (entry: ComponentStackEntry, toPath: string?, toRouter: Router?) -> ()

	local function closeTopComponent(toPath: string?, toRouter: Router?)
		if #_componentStack == 0 then
			return
		end

		local entry: ComponentStackEntry = _componentStack[#_componentStack]

		if not entry then
			return
		end

		closeComponent(entry, toPath, toRouter)
	end

	local function closeAllComponents(toPath: string?, toRouter: Router?)
		while #_componentStack > 0 do
			closeTopComponent(toPath, toRouter)
		end
	end

	local function closeAllSpawnedComponents(toPath: string?, toRouter: Router?)
		while #_spawnedInstances > 0 do
			local entry: ComponentStackEntry = _spawnedInstances[#_spawnedInstances]

			if not entry then
				return
			end

			closeSpawnedComponent(entry, toPath, toRouter)
		end
	end

	local function deactivateRoute(
		route: RouteRecord,
		toRouter: Router?,
		toPath: string?
	)
		local fromRouter: Router? = route.subRouter
		local fromPath: string = route.fullPath

		local routeButler: any = route._butler

		if not routeButler then
			routeButler = Butler.new()
			route._butler = routeButler
		end

		if fromRouter then
			fromPath = fromRouter:getCurrentPath() or route.fullPath
		end

		if route.subRouter then
			route.subRouter:deactivate(toPath, toRouter)
		end

		if route.state == Router.State.Closed then
			return
		end

		route.state = Router.State.Closing
		route._stateStream:Set(Router.State.Closing)

		if #route.onCloseCallbacks > 0 then
			local callbackRouter: Router = route.subRouter or routerInstance

			local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
				callbackRouter,
				fromRouter,

				toRouter
			)

			local request = attachRequestHooks({
				path       = route.fullPath,
				from       = fromRouter,
				to         = toRouter,
				fromPath   = fromPath,
				toPath     = toPath,
				butler     = routeButler,
				isEntering = isEntering,
				isLeaving  = isLeaving,
				state      = Router.State.Closing,
				params     = route.activeParams,
				router     = callbackRouter,
				handle     = nil,
			} :: Request)

			for _, callback: (Request) -> () in route.onCloseCallbacks do
				callback(request)
			end
		end

		route.state = Router.State.Closed
		route._stateStream:Set(Router.State.Closed)

		route.activeParams = nil
		route._paramsStream:Set(nil)

		if route._butler then
			route._butler:Destroy()
			route._butler = nil
		end
	end

	closeComponent = function(
		entry: ComponentStackEntry,
		toPath: string?,
		toRouter: Router?
	)
		if entry._destroyed then
			return
		end

		entry._destroyed = true

		local stackIndex: number? = table.find(_componentStack, entry)

		if stackIndex then
			table.remove(_componentStack, stackIndex)
		end

		local handle: ComponentHandle? = entry.handle
		local requestButler: Butler.Butler?

		if handle and handle.butler then
			requestButler = handle.butler
		end

		if not requestButler then
			requestButler = Butler.new()
		end

		if handle and handle.butler then
			handle.butler:Destroy()
		end

		local config: ComponentConfig = _components[entry.name]

		if config and #config.onCloseCallbacks > 0 then
			local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
				routerInstance,
				routerInstance,

				toRouter
			)

			local request = attachRequestHooks({
				path       = entry.fullPath,
				from       = routerInstance,
				to         = toRouter,
				fromPath   = entry.fullPath,
				toPath     = toPath,
				butler     = requestButler,
				isEntering = isEntering,
				isLeaving  = isLeaving,
				state      = Router.State.Closing,
				params     = entry.params,
				router     = routerInstance,
				handle     = handle,
			} :: Request)

			for _, callback: (Request) -> () in config.onCloseCallbacks do
				callback(request)
			end
		end

		if not handle and requestButler then
			requestButler:Destroy()
		end

		if entry._paramsComputed then
			entry._paramsComputed:Destroy()
			entry._paramsComputed = nil
		end

		if entry._paramsValue then
			entry._paramsValue:Destroy()
			entry._paramsValue = nil
		end

		syncRouterStreams()
	end

	closeSpawnedComponent = function(
		entry: ComponentStackEntry,
		toPath: string?,
		toRouter: Router?
	)
		if entry._destroyed then
			return
		end

		entry._destroyed = true

		local spawnedIndex: number? = table.find(_spawnedInstances, entry)

		if spawnedIndex then
			table.remove(_spawnedInstances, spawnedIndex)
		end

		local handle: ComponentHandle? = entry.handle
		local requestButler: Butler.Butler?

		if handle and handle.butler then
			requestButler = handle.butler
		end

		if not requestButler then
			requestButler = Butler.new()
		end

		if handle and handle.butler then
			handle.butler:Destroy()
		end

		local config: ComponentConfig = _components[entry.name]

		if config and #config.onCloseCallbacks > 0 then
			local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
				routerInstance,
				routerInstance,

				toRouter
			)

			local request = attachRequestHooks({
				path       = entry.fullPath,
				from       = routerInstance,
				to         = toRouter,
				fromPath   = entry.fullPath,
				toPath     = toPath,
				butler     = requestButler,
				isEntering = isEntering,
				isLeaving  = isLeaving,
				state      = Router.State.Closing,
				params     = entry.params,
				router     = routerInstance,
				handle     = handle,
			} :: Request)

			for _, callback: (Request) -> () in config.onCloseCallbacks do
				callback(request)
			end
		end

		if not handle and requestButler then
			requestButler:Destroy()
		end

		if entry._paramsComputed then
			entry._paramsComputed:Destroy()

			entry._paramsComputed = nil
		end

		if entry._paramsValue then
			entry._paramsValue:Destroy()

			entry._paramsValue = nil
		end
	end

	function routerInstance:onOpen(callback: (request: Request) -> ()): Router
		if _parentRoute then
			table.insert(_parentRoute.onOpenCallbacks, callback)
		end

		return self
	end

	function routerInstance:onClose(callback: (request: Request) -> ()): Router
		if _parentRoute then
			table.insert(_parentRoute.onCloseCallbacks, callback)
		end

		return self
	end

	function routerInstance:create(path: string): Router
		local normalized: string = normalizePath(path)
		local fullPath: string = resolveFullPath(path)

		local route: RouteRecord = {
			name            = normalized,
			fullPath        = fullPath,
			state           = Router.State.Closed,
			activeParams    = nil,
			_butler         = nil,
			onOpenCallbacks = {},
			onCloseCallbacks = {},
			subRouter       = nil,
			_stateStream    = Stream.Value(Router.State.Closed),
			_paramsStream   = Stream.Value(nil :: Params?),
			_syncParent     = syncRouterStreams,
		}

		_routes[normalized] = route :: RouteRecord

		local subRouter: Router = Router.new(fullPath, route :: RouteRecord)

		subRouter.name = normalized
		subRouter.parent = self
		subRouter.root = self.root or self

		subRouter.state = Stream.Computed(function(): RouterState
			return route._stateStream:Get()
		end)

		subRouter.params = Stream.Computed(function(): Params?
			return route._paramsStream:Get()
		end)

		subRouter.isActive = Stream.Computed(function(): boolean
			return route._stateStream:Get() == Router.State.Open
		end)

		route.subRouter = subRouter :: any

		return subRouter
	end

	function routerInstance:component(name: string): ComponentBuilder
		local config: ComponentConfig = {
			name            = name,
			onOpenCallbacks = {},
			onCloseCallbacks = {},
		}

		_components[name] = config

		local builder: ComponentBuilder = {} :: any

		function builder.onOpen(
			_: ComponentBuilder,
			callback: (request: Request) -> ()
		): ComponentBuilder
			table.insert(config.onOpenCallbacks, callback)

			return builder
		end

		function builder.onClose(
			_: ComponentBuilder,
			callback: (request: Request) -> ()
		): ComponentBuilder
			table.insert(config.onCloseCallbacks, callback)

			return builder
		end

		return builder
	end

	function routerInstance:getParent(name: string?): Router?
		if not name then
			return self.parent
		end

		local target: string = normalizePath(name)
		local current: Router? = self.parent

		while current do
			if current.name == target then
				return current
			end

			current = current.parent
		end

		warn("[Router] Ancestor not found:", name)

		return nil
	end

	function routerInstance:store(key: string): Stream.Stream<any>
		local storeStream = _storeStreams[key]

		if not storeStream then
			storeStream = Stream.Value(nil :: any) :: Stream.Stream<any>
			_storeStreams[key] = storeStream
		end

		return storeStream
	end

	function routerInstance:setStore(key: string, value: any)
		self:store(key):Set(value)
	end

	function routerInstance:getStore(key: string): any
		return self:store(key):Get()
	end

	function routerInstance:defineStore(defaults: Params)
		for key: string, defaultValue: any in defaults do
			local storeStream = self:store(key)

			if storeStream:Get() == nil then
				storeStream:Set(defaultValue)
			end
		end
	end

	function routerInstance:setParams(params: Params?)
		if not _parentRoute then
			warn("[Router] Cannot setParams on root router")

			return
		end

		local state: RouterState = _parentRoute._stateStream:Get()

		if state ~= Router.State.Open and state ~= Router.State.Opening then
			warn("[Router] Cannot setParams on inactive route:", _basePath, "(state:", state, ")")

			return
		end

		_parentRoute.activeParams = params
		_parentRoute._paramsStream:Set(params)

		if _parentRoute._syncParent then
			_parentRoute._syncParent()
		end
	end

	function routerInstance:spawn(name: string, params: Params?): ComponentHandle?
		local component: ComponentConfig = _components[name]

		if not component then
			warn("[Router] Component not found:", name, "in", _basePath)

			return nil
		end

		local fromPath: string = self:getCurrentPath() or _basePath
		local fullPath: string = getActiveBasePath() .. "/" .. name

		local paramsValue    = Stream.Value(params)

		local paramsComputed = Stream.Computed(function()
			return paramsValue:Get()
		end)

		local butler: Butler.Butler = Butler.new()

		local entry: ComponentStackEntry = {
			name            = name,
			fullPath        = fullPath,
			params          = params,
			handle          = nil,
			_destroyed      = false,
			_paramsValue    = paramsValue,
			_paramsComputed = paramsComputed,
		}

		local handle: ComponentHandle = {
			router = self,
			butler = butler,

			params = paramsComputed,

			setParams = function(_: ComponentHandle, newParams: Params?)
				if entry._destroyed then
					warn("[Router] Cannot setParams on destroyed component:", name)

					return
				end

				entry.params = newParams

				paramsValue:Set(newParams)
			end,

			Destroy = function(_: ComponentHandle)
				closeSpawnedComponent(entry, nil, nil)
			end,
		}

		entry.handle = handle

		table.insert(_spawnedInstances, entry)

		if #component.onOpenCallbacks > 0 then
			local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
				self,
				self,
				self
			)

			local request = attachRequestHooks({
				path       = fullPath,
				from       = self,
				to         = self,
				fromPath   = fromPath,
				toPath     = fullPath,
				butler     = butler,
				isEntering = isEntering,
				isLeaving  = isLeaving,
				state      = Router.State.Opening,
				params     = params,
				router     = self,
				handle     = handle,
			} :: Request)

			for _, callback: (Request) -> () in component.onOpenCallbacks do
				callback(request)
			end
		end

		return handle
	end

	function routerInstance:push(path: string, params: Params?): ComponentHandle?
		local rawName: string = path

		if string.sub(rawName, 1, 1) == "/" then
			rawName = string.sub(rawName, 2)
		end

		local component: ComponentConfig = _components[rawName]

		if component then
			if #_componentStack > 0 and _componentStack[#_componentStack].name == rawName then
				return _componentStack[#_componentStack].handle
			end

			local fromPath: string = self:getCurrentPath() or _basePath
			local fullPath: string = buildComponentPath(rawName)

			local paramsValue    = Stream.Value(params)
			
			local paramsComputed = Stream.Computed(function()
				return paramsValue:Get()
			end)

			local butler: Butler.Butler = Butler.new()

			local entry: ComponentStackEntry = {
				name            = rawName,
				fullPath        = fullPath,
				params          = params,
				handle          = nil,
				_destroyed      = false,
				_paramsValue    = paramsValue,
				_paramsComputed = paramsComputed,
			}

			local handle: ComponentHandle = {
				router = self,
				butler = butler,

				params = paramsComputed,

				setParams = function(_: ComponentHandle, newParams: Params?)
					if entry._destroyed then
						warn("[Router] Cannot setParams on destroyed component:", rawName)

						return
					end

					entry.params = newParams

					paramsValue:Set(newParams)
				end,

				Destroy = function(_: ComponentHandle)
					closeComponent(entry, nil, nil)
				end,
			}

			entry.handle = handle

			table.insert(_componentStack, entry)

			syncRouterStreams()

			if #component.onOpenCallbacks > 0 then
				local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
					self,
					self,
					self
				)

				local request = attachRequestHooks({
					path       = fullPath,
					from       = self,
					to         = self,
					fromPath   = fromPath,
					toPath     = fullPath,
					butler     = butler,
					isEntering = isEntering,
					isLeaving  = isLeaving,
					state      = Router.State.Opening,
					params     = params,
					router     = self,
					handle     = handle,
				} :: Request)

				for _, callback: (Request) -> () in component.onOpenCallbacks do
					callback(request)
				end
			end

			return handle
		end

		local normalized: string = normalizePath(path)
		local route: RouteRecord = _routes[normalized]

		if not route then
			warn("[Router] Route not found:", normalized, "in", _basePath)

			return nil
		end

		if _currentRouteName == normalized and route.state == Router.State.Open and #_componentStack == 0 then
			return nil
		end

		closeAllComponents(route.fullPath, route.subRouter)
		closeAllSpawnedComponents(route.fullPath, route.subRouter)

		local fromRoute: Router? = nil
		local fromPath: string? = nil

		if _currentRouteName then
			local current: RouteRecord = _routes[_currentRouteName]

			if current then
				fromRoute = current.subRouter
				fromPath = if fromRoute then fromRoute:getCurrentPath() or current.fullPath else current.fullPath

				deactivateRoute(current, route.subRouter, route.fullPath)
			end
		end

		_currentRouteName = normalized

		route.activeParams = params
		route._paramsStream:Set(params)

		route.state = Router.State.Opening
		route._stateStream:Set(Router.State.Opening)

		if route._butler then
			route._butler:Destroy()
		end

		route._butler = Butler.new()

		if #route.onOpenCallbacks > 0 then
			local callbackRouter: Router = route.subRouter or self
			
			local isEntering: boolean, isLeaving: boolean = computeTransitionFlags(
				callbackRouter,
				fromRoute,
				route.subRouter
			)

			local routeButler: Butler.Butler = route._butler :: Butler.Butler

			local request = attachRequestHooks({
				path       = route.fullPath,
				from       = fromRoute,
				to         = route.subRouter,
				fromPath   = fromPath,
				toPath     = route.fullPath,
				butler     = routeButler,
				isEntering = isEntering,
				isLeaving  = isLeaving,
				state      = Router.State.Opening,
				params     = params,
				router     = callbackRouter,
				handle     = nil,
			} :: Request)

			for _, callback: (Request) -> () in route.onOpenCallbacks do
				callback(request)
			end
		end

		route.state = Router.State.Open
		route._stateStream:Set(Router.State.Open)

		syncRouterStreams()

		return nil
	end

	function routerInstance:pop()
		if #_componentStack > 0 then
			closeTopComponent(nil, nil)

			return
		end

		if not _currentRouteName then
			return
		end

		local route: RouteRecord = _routes[_currentRouteName]

		if route then
			closeAllSpawnedComponents(nil, nil)
			deactivateRoute(route, nil, nil)
		end

		_currentRouteName = nil

		syncRouterStreams()
	end

	function routerInstance:deactivate(toPath: string?, toRouter: Router?)
		closeAllComponents(toPath, toRouter)
		closeAllSpawnedComponents(toPath, toRouter)

		if not _currentRouteName then
			return
		end

		local route: RouteRecord = _routes[_currentRouteName]

		if route then
			deactivateRoute(route, toRouter, toPath)
		end

		_currentRouteName = nil

		syncRouterStreams()
	end

	function routerInstance:getCurrentPath(): string?
		if #_componentStack > 0 then
			return _componentStack[#_componentStack].fullPath
		end

		if not _currentRouteName then
			return nil
		end

		local route: RouteRecord = _routes[_currentRouteName]

		if not route then
			return nil
		end

		if route.subRouter then
			local subPath: string? = route.subRouter:getCurrentPath()

			if subPath then
				return subPath
			end
		end

		return route.fullPath
	end

	function routerInstance:getRootRoute(): Router
		local current: Router = self

		while current.parent and current.parent.parent do
			current = current.parent
		end

		return current
	end

	function routerInstance:contains(other: Router?): boolean
		return containsRouter(self, other)
	end

	function routerInstance:isDescendantOf(other: Router?): boolean
		if not other then
			return false
		end

		return containsRouter(other, self)
	end

	function routerInstance:sharesRoot(other: Router?): boolean
		if not other then
			return false
		end

		return self:getRootRoute() == other:getRootRoute()
	end

	function routerInstance:getBasePath(): string
		return _basePath
	end

	function routerInstance:getState(path: string): RouterState
		local normalized: string = normalizePath(path)
		local route: RouteRecord = _routes[normalized]

		if route then
			return route.state
		end

		return Router.State.Closed
	end

	function routerInstance:destroy()
		self:deactivate()

		if self.state then
			self.state:Destroy()
			self.state = nil
		end

		if self.params then
			self.params:Destroy()
			self.params = nil
		end

		if self.isActive then
			self.isActive:Destroy()
			self.isActive = nil
		end

		self.currentPath:Destroy()
		self.currentRoute:Destroy()
		self.currentParams:Destroy()

		_currentPathValue:Destroy()
		_currentRouteValue:Destroy()
		_currentParamsValue:Destroy()

		for _, route: RouteRecord in _routes do
			if route.subRouter then
				route.subRouter:destroy()
				route.subRouter = nil
			end

			if route._stateStream then
				route._stateStream:Destroy()
				route._stateStream = nil :: any
			end

			if route._paramsStream then
				route._paramsStream:Destroy()
				route._paramsStream = nil :: any
			end

			if route._butler then
				route._butler:Destroy()
				route._butler = nil
			end
		end

		for _, storeStream in _storeStreams do
			storeStream:Destroy()
		end

		table.clear(_routes)
		table.clear(_components)
		table.clear(_componentStack)
		table.clear(_spawnedInstances)
		table.clear(_storeStreams)
	end

	return routerInstance
end

return table.freeze(Router :: RouterModule)