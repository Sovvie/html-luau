--!strict
--!native
--!optimize 2
--!nolint

local Stream = {}
Stream.__index = Stream

type CleanupTask = () -> () | { Destroy: (any) -> () } | RBXScriptConnection

export type StreamType = "Value" | "Computed"

export type StreamObject = {
    _value: any,
    _streamType: StreamType,

    _listeners: { [any]: (any, any) -> () },

    _dependents: { [any]: StreamObject },
    _dependencySet: { [StreamObject]: boolean },

    _callback: (() -> any)?,

    _Update: (self: StreamObject) -> (),
    Destroy: (self: StreamObject) -> (),
}

export type Stream<T> = StreamObject & {
    _value: T,

    Get: (self: Stream<T>) -> T,
    Set: (self: Stream<T>, newValue: T) -> (),
}

type PropsTable = { [string]: any }

local activeComputation: Stream<any>? = nil

local function cleanup(task: CleanupTask?)
	if not task then return end
	
	if typeof(task) == "function" then
		task()
	elseif typeof(task) == "RBXScriptConnection" then
		task:Disconnect()
	elseif typeof(task) == "table" and task.Destroy then
		task:Destroy()
	end
end

local function createStream<T>(initialValue: T, callback: (() -> T)?, streamType: StreamType): Stream<T>
    local self: any = setmetatable({}, Stream) :: any

    self._value = initialValue
    self._streamType = streamType
    self._listeners = {}
    self._dependents = {}
    self._dependencySet = {}
    self._callback = callback

    return self :: Stream<T>
end

function Stream:Get()
    local self = self :: Stream<any>

    if activeComputation and activeComputation ~= self then
        activeComputation._dependencySet[self] = true

        self._dependents[activeComputation] = activeComputation
    end

    return self._value
end

function Stream:Set(newValue: any)
    local self = self :: Stream<any>

    if self._callback then
        error("Cannot manually set a Computed stream.")
    end

    local oldValue: any = self._value

    if oldValue == newValue then
        return
    end

    self._value = newValue

    for _, listener: (any, any) -> () in pairs(self._listeners) do
        task.spawn(listener, oldValue, newValue)
    end

    local dependentsSnapshot: { StreamObject } = {}

    for dep: StreamObject in pairs(self._dependents) do
        table.insert(dependentsSnapshot, dep)
    end

    for _, dependent: StreamObject in ipairs(dependentsSnapshot :: {StreamObject}) do
        dependent:_Update()
    end
end

function Stream:_Update()
    local self = self :: Stream<any>

    if not self._callback then
        return
    end

    for oldDependency: StreamObject in pairs(self._dependencySet) do
        oldDependency._dependents[self] = nil
    end

    table.clear(self._dependencySet)

    local oldValue: any = self._value

    local prevActive = activeComputation

    activeComputation = self

    local success: boolean, result: any = pcall(self._callback :: () -> any)

    activeComputation = prevActive

    if not success then
        warn("[Stream] Error in Computed:", result)

        return
    end

    if result ~= oldValue then
        self._value = result

        for _, listener: (any, any) -> () in pairs(self._listeners) do
            task.spawn(listener, oldValue, result)
        end

        for dependent: StreamObject in pairs(self._dependents) do
            dependent:_Update()
        end
    end
end

function Stream:Destroy()
    local self = self :: Stream<any>

    self._listeners = {}

    for dep: StreamObject in pairs(self._dependencySet) do
        dep._dependents[self] = nil
    end

    self._dependencySet = {}
    self._dependents = {}
end

local function setInstanceProperty(instance: Instance, key: string, value: any)
	(instance :: any)[key] = value
end

local function getInstanceProperty(instance: Instance, key: string): any
	return (instance :: any)[key]
end

function Stream.Value<T>(initialValue: T): Stream<T>
    return createStream(initialValue, nil, "Value")
end

function Stream.Computed<T>(callback: () -> T): Stream<T>
    local computation = createStream(nil :: T, callback, "Computed")

    computation:_Update()

    return computation
end

function Stream.typeof(target: any): StreamType?
    if getmetatable(target) ~= Stream then
        return nil
    end

    local stream = target :: StreamObject

    return stream._streamType
end

function Stream.Listen(target: any, callbackOrProps: any): (() -> ())?
	if Stream.typeof(target) then
		local stream = target :: Stream<any>
		
		local callback: (any, any) -> () = callbackOrProps :: (any, any) -> ()

		local key: any = newproxy()
		
		stream._listeners[key] = callback

		return function()
			stream._listeners[key] = nil
		end
	end

	if typeof(target) == "table" or typeof(target) == "Instance" then
		return Stream.Bind(target)(callbackOrProps)
	end

	return nil
end

function Stream.Bind(target: any): (PropsTable) -> () -> ()
	return function(props: PropsTable): () -> ()
		local cleanups: {CleanupTask} = {}

		for key: string, value: any in pairs(props) do
			if Stream.typeof(value) then
				local stream = value :: Stream<any>

				if typeof(target) == "Instance" then
    				setInstanceProperty(target, key, stream:Get())
				else
    				target[key] = stream:Get()
				end

				local disconnect: (() -> ())? = Stream.Listen(stream, function(_, newVal)
					if typeof(target) == "Instance" then
						setInstanceProperty(target, key, newVal)
					else
						target[key] = newVal
					end
				end)

				if disconnect then table.insert(cleanups, disconnect) end
				
			elseif typeof(target) == "Instance" and string.sub(key, 1, 8) == "Changed_" then
				local propName: string = string.sub(key, 9)
				
				local callback: (any, any) -> () = value :: (any, any) -> ()
				
				local inst: Instance = target :: Instance

				local currentVal: any = getInstanceProperty(inst, propName)
				
				local conn: RBXScriptConnection = inst:GetPropertyChangedSignal(propName):Connect(function()
					local newVal: any = getInstanceProperty(inst, propName)
					
					callback(currentVal, newVal)
					
					currentVal = newVal
				end)
				
				table.insert(cleanups, conn)

			elseif typeof(target) == "Instance" and string.sub(key, 1, 10) == "Attribute_" then
				local attrName: string = string.sub(key, 11)
				
				local callback: (any, any) -> () = value :: (any, any) -> ()
				
				local inst: Instance = target :: Instance

				local currentVal: unknown? = inst:GetAttribute(attrName)
				
				local conn: RBXScriptConnection = inst:GetAttributeChangedSignal(attrName):Connect(function()
					
					local newVal: unknown? = inst:GetAttribute(attrName)
					
					callback(currentVal, newVal)
					
					currentVal = newVal
				end)
				
				table.insert(cleanups, conn)

			elseif typeof(target) == "Instance" and typeof(value) == "function" and (target :: any)[key] and typeof((target :: any)[key].Connect) == "function" then
				local conn: RBXScriptConnection = ((target :: any)[key] :: RBXScriptSignal):Connect(value)
				
				table.insert(cleanups, conn)

			else
				if typeof(target) == "Instance" then
					setInstanceProperty(target, key, value)
				else
					target[key] = value
				end
			end
		end

		return function()
			for _, task: CleanupTask in ipairs(cleanups) do
				cleanup(task)
			end
		end
	end
end

function Stream.New(className: string, parent: Instance?): (PropsTable) -> (Instance, () -> ())
	return function(props: PropsTable): (Instance, () -> ())
		local instance = Instance.new(className)

		local children: any = props.Children
		
		if children then
			props.Children = nil
			
			for _, child: unknown in pairs(children) do
				if typeof(child) == "Instance" then
					child.Parent = instance
				end
			end
		end

		if parent then
			instance.Parent = parent
		end

		local cleanupBind: () -> () = Stream.Bind(instance)(props) :: () -> ()

		local function fullCleanup()
			cleanupBind()
			
			instance:Destroy()
		end

		return instance, fullCleanup
	end
end

Stream.get = Stream.Get
Stream.set = Stream.Set

return Stream