terminator_Extras = terminator_Extras or {}

-- the map in chunks, each built on its own in the background, for whatever finds its way around
-- the strider's routes sit on it, see terminator_bigvehicle/sv_routes.lua
--
-- local kind = regions.Register( "crawler", {
--     chunkSize = 1024,
--     isWanted = function() return crawlersOut > 0 end, -- nothing new's built otherwise
--     levelFor = function( kind, key ) return "full" end, -- or "coarse", or nil, it can't be built yet
--     build = function( kind, chunk ) return function() end end, -- works chunk out, returns what puts it in with its neighbours
-- } )
-- regions.Wake( kind, key ) -- a chunk could be built now
-- regions.Rebuild( kind, key ) -- what's there changed
-- kind.chunks[key] -- what's built, whatever build put on it
--
-- nothing here knows what's in a chunk, regions, crossings, what they cost, that's all the kind's
-- Building makes the chunks, Forgetting drops the ones nobody uses, Searching is A* over whatever a kind steps between, Drawing is for a kind's debug view
local regions = terminator_Extras.regions or {}
terminator_Extras.regions = regions

local timing = terminator_Extras.bigVehicleTiming
local thinking = terminator_Extras.bigVehicleThinking

local cfg = terminator_Extras.TuningTable( regions, "Cfg", {
    buildSecondsPerTick = 0.002, -- every kind shares it, at most, see thinking.BuildShare
    slowShare = 0.1, -- of that, for chunks nobody's waiting on, see isSlow in regions.Register
    -- a chunk that changed is built again once it's stopped changing this long
    -- props tumbling and a wall coming down change it over and over, every rebuild in between was thrown away
    settleSeconds = 0.5,
    sortSeconds = 1, -- the queues are sorted again this often, see regions.SortNearest
    -- a search in a coroutine yields every this many nodes it opens, every yield's one of the pathing budget every bot shares
    searchYieldEvery = 16,
    -- and it can stop for the tick every this many, that costs none of that budget
    -- a strider wandering, scoring 16 places took 0.7ms, most of what a coroutine gets
    searchPauseEvery = 4,
} )

-- built chunks outlive autorefresh, they're expensive
-- [name] = what Register was given, plus chunks = { [key] = chunk }, queue = { key, ... }, see regions.SortNearest, queued = { [key] = true }
-- slowQueue, like queue, the ones that can wait, settling = { [key] = when it's ready }, and building = { key, chunk, thread, isSlow }
regions.kinds = regions.kinds or {}
-- saved over, the builder runs again before each kind's file has registered it again
for _, kind in pairs( regions.kinds ) do
    kind.slowQueue = kind.slowQueue or {}
    kind.slowSecondsLeft = kind.slowSecondsLeft or 0

end

local math_floor = math.floor

--[[------------------------------------
    Chunks
    cubes of kind.chunkSize from the world's origin
--------------------------------------]]

--[[---
    regions.ChunkKey
    @desc A number naming a chunk, for keying tables by chunk. ±16384 maps fit in chunks of 32 and up.
    @param cx number
    @param cy number
    @param cz number
    @return number
---]]
function regions.ChunkKey( cx, cy, cz )
    return ( cx + 512 ) + ( cy + 512 ) * 1024 + ( cz + 512 ) * 1048576

end

--[[---
    regions.ChunkCoords
    @desc The chunk a key names, ChunkKey backwards.
    @param key number
    @return number cx
    @return number cy
    @return number cz
---]]
function regions.ChunkCoords( key )
    return key % 1024 - 512, math_floor( key / 1024 ) % 1024 - 512, math_floor( key / 1048576 ) - 512

end

--[[---
    regions.ChunkAt
    @desc The chunk pos is in.
    @param kind table
    @param pos Vector
    @return number cx
    @return number cy
    @return number cz
---]]
function regions.ChunkAt( kind, pos )
    local size = kind.chunkSize
    return math_floor( pos.x / size ), math_floor( pos.y / size ), math_floor( pos.z / size )

end

local chunkKey = regions.ChunkKey
local chunkCoords = regions.ChunkCoords
local chunkAt = regions.ChunkAt

--[[---
    regions.ChunkBounds
    @desc The corners of a chunk, built or not.
    @param kind table
    @param key number
    @return Vector, Vector, mins and maxs
---]]
function regions.ChunkBounds( kind, key )
    local size = kind.chunkSize
    local cx, cy, cz = chunkCoords( key )
    local mins = Vector( cx * size, cy * size, cz * size )
    return mins, mins + Vector( size, size, size )

end

--[[------------------------------------
    Building
    one builder, a little each tick, the kinds take turns, or a strider would stand there waiting on a whole navmesh
    a chunk's read as it was until its new one goes in
--------------------------------------]]

-- the sorts' own, refilled every call
local sortSpots = {} -- x, y, z for each consumer
local sortKeys = {} -- the queue as it was
local sortRanks = {} -- each one's rank, and where it was in the queue, as one number
local rankSpan = 1048576 -- past any queue's length, a squared distance times this still fits a number exactly

-- lowest rankOf( key ) first, 0 up to a squared distance across the map
local function sortByRank( queue, rankOf )
    local count = #queue
    for i = 1, count do
        local key = queue[i]
        sortKeys[i] = key
        sortRanks[i] = math_floor( rankOf( key ) ) * rankSpan + i

    end
    for i = count + 1, #sortRanks do
        sortKeys[i] = nil
        sortRanks[i] = nil

    end
    -- plain numbers, no compare function, calling one back for every pair was a 50ms stall a second with 3400 queued
    table.sort( sortRanks )
    for i = 1, count do queue[i] = sortKeys[sortRanks[i] % rankSpan] end

end
sortByRank = timing.Wrap( "regions sort queue", sortByRank )

--[[---
    regions.SortNearest
    @desc Sorts a queue of chunks, nearest to any consumer first.
        Oldest first, a strider walked off faster than its chunks got built, they filled in where it used to be.
    @param queue table, chunk keys, sorted in place
    @param centreOf function( key ), returns x, y, z
    @param consumers table, a list of Vectors, where chunks are needed. Empty, the queue's left as it was.
---]]
function regions.SortNearest( queue, centreOf, consumers )
    if #queue < 2 or #consumers == 0 then return end

    local spotCount = #consumers * 3
    for i, pos in ipairs( consumers ) do
        local k = ( i - 1 ) * 3
        sortSpots[k + 1], sortSpots[k + 2], sortSpots[k + 3] = pos:Unpack()

    end
    sortByRank( queue, function( key )
        local x, y, z = centreOf( key )
        local best = math.huge
        for k = 1, spotCount, 3 do
            local dx, dy, dz = sortSpots[k] - x, sortSpots[k + 1] - y, sortSpots[k + 2] - z
            best = math.min( best, dx * dx + dy * dy + dz * dz )

        end
        return best

    end )
end

-- someone can be waiting on one that wasn't when it was queued, or not any more
local function splitQueues( kind )
    local isSlow = kind.isSlow
    if not isSlow then return end

    local queue = {}
    local slowQueue = {}
    for _, from in ipairs( { kind.queue, kind.slowQueue } ) do
        for _, key in ipairs( from ) do
            local to = isSlow( kind, key ) and slowQueue or queue
            to[#to + 1] = key

        end
    end
    kind.queue = queue
    kind.slowQueue = slowQueue

end

local function sortQueue( kind )
    if CurTime() < kind.nextSort then return end
    kind.nextSort = CurTime() + cfg.sortSeconds
    splitQueues( kind )
    if kind.rank then
        sortByRank( kind.queue, function( key ) return kind.rank( kind, key ) end )
        return

    end
    if not kind.consumers then return end

    local size = kind.chunkSize
    regions.SortNearest( kind.queue, function( key )
        local cx, cy, cz = chunkCoords( key )
        return ( cx + 0.5 ) * size, ( cy + 0.5 ) * size, ( cz + 0.5 ) * size

    end, kind.consumers( kind ) )

end

local function queueBuild( kind, key )
    if kind.queued[key] then return end
    kind.queued[key] = true
    local queue = kind.isSlow and kind.isSlow( kind, key ) and kind.slowQueue or kind.queue
    queue[#queue + 1] = key

end

local function isBuilding( kind, key )
    local job = kind.building
    return job ~= nil and job.key == key

end

--[[---
    regions.Wake
    @desc Queues a chunk if it can be built and isn't, or it's coarse and could be full now.
        One that's being built is looked at again once it's done.
    @param kind table
    @param key number
---]]
function regions.Wake( kind, key )
    if kind.queued[key] or isBuilding( kind, key ) then return end

    local level = kind.levelFor( kind, key )
    if not level then return end
    local chunk = kind.chunks[key]
    if chunk and ( chunk.level == "full" or level == "coarse" ) then return end
    queueBuild( kind, key )

end

--[[---
    regions.Rebuild
    @desc What's in a built chunk changed, it's built over once that settles, see settleSeconds. Not built, nothing to do.
        It only queues, so it's safe to call from anywhere, the middle of a build included.
    @param kind table
    @param key number
---]]
function regions.Rebuild( kind, key )
    if not kind.chunks[key] and not isBuilding( kind, key ) then return end
    -- the timing report's churn, a prop moved, a wall broke
    if timing.On then timing.Work( "regions rebuilt", 1 ) end
    kind.settling[key] = CurTime() + cfg.settleSeconds

end

local function queueSettled( kind )
    local now = CurTime()
    for key, readyAt in pairs( kind.settling ) do
        if now < readyAt then continue end
        kind.settling[key] = nil
        queueBuild( kind, key )

    end
end

--[[---
    regions.Forget
    @desc Drops everything a kind has built, queued or settling. Nothing's built again till something wakes it.
    @param kind table
---]]
function regions.Forget( kind )
    kind.building = nil
    table.Empty( kind.chunks )
    table.Empty( kind.queue )
    table.Empty( kind.slowQueue )
    table.Empty( kind.queued )
    table.Empty( kind.settling )

end

--[[---
    regions.Remove
    @desc Drops one built chunk. Whatever its neighbours keep of it is the kind's to clear first. Wake builds it again.
        A build under way on it, or right beside it, could have read it, so that one starts over.
    @param kind table
    @param key number
---]]
function regions.Remove( kind, key )
    kind.chunks[key] = nil
    kind.settling[key] = nil

    local job = kind.building
    if not job then return end
    local ax, ay, az = chunkCoords( key )
    local bx, by, bz = chunkCoords( job.key )
    if math.abs( ax - bx ) + math.abs( ay - by ) + math.abs( az - bz ) > 1 then return end
    kind.building = nil
    queueBuild( kind, job.key )

end

-- the next chunk to build, skipping any that can't be any more
local function nextJob( kind )
    while #kind.queue > 0 or #kind.slowQueue > 0 do
        local isSlow = #kind.queue <= 0
        local key = table.remove( isSlow and kind.slowQueue or kind.queue, 1 )
        kind.queued[key] = nil
        local level = kind.levelFor( kind, key )
        if not level then continue end

        local cx, cy, cz = chunkCoords( key )
        local size = kind.chunkSize
        local chunk = {
            key = key,
            cx = cx,
            cy = cy,
            cz = cz,
            minX = cx * size,
            minY = cy * size,
            minZ = cz * size,
            level = level,
        }
        return {
            key = key,
            chunk = chunk,
            thread = coroutine.create( kind.build ),
            isSlow = isSlow,
        }

    end
end

-- putIn is out here so it can't yield, a search never sees a chunk half in
local function finishJob( kind, job, putIn )
    kind.building = nil
    putIn()
    local chunk = job.chunk
    -- which build this is, stamped as it goes in, a search part way through read the old one
    chunk.builtAt = CurTime()
    kind.chunks[job.key] = chunk
    if timing.On then timing.Work( "regions build", 1 ) end -- chunks finished, the report's us/work is a chunk's cost
    -- it could have gone full while it was built coarse
    regions.Wake( kind, job.key )

end

-- the kind's build, up to its next yield, false when it's got nothing to do
local function buildSome( kind )
    local job = kind.building
    if not job then
        job = kind.isWanted( kind ) and nextJob( kind )
        if not job then return false end
        kind.building = job

    end

    local ok, result = coroutine.resume( job.thread, kind, job.chunk )
    if not ok then
        ErrorNoHaltWithStack( "regions, a " .. kind.name .. " chunk failed to build: " .. tostring( result ) )
        kind.building = nil -- not again, it'd only fail again

    elseif coroutine.status( job.thread ) == "dead" then
        finishJob( kind, job, result )

    end
    return true

end

-- whether what the kind would do next can wait, a slow one that's part way is rushed when someone's waiting behind it
local function isSlowNow( kind )
    if #kind.queue > 0 then return false end
    local job = kind.building
    return not job or job.isSlow

end

local busy = {} -- the kinds with something to build, refilled every tick
local turn = 0 -- carries on over ticks, or the first kind would always go first

local buildTick = timing.Wrap( "regions build", function()
    table.Empty( busy )
    for _, kind in pairs( regions.kinds ) do
        queueSettled( kind )
        -- what it's started is finished, wanted or not
        if kind.building or ( #kind.queue + #kind.slowQueue > 0 and kind.isWanted( kind ) ) then busy[#busy + 1] = kind end

    end
    if #busy == 0 then return end
    local buildSeconds = cfg.buildSecondsPerTick * thinking.BuildShare()
    local slowSeconds = buildSeconds * cfg.slowShare
    for _, kind in ipairs( busy ) do
        sortQueue( kind )
        -- one step can take longer than a tick's worth, it sits out the next few then
        kind.slowSecondsLeft = math.min( kind.slowSecondsLeft + slowSeconds, slowSeconds )

    end

    local now = SysTime()
    local giveUpAt = now + buildSeconds
    while #busy > 0 and now < giveUpAt do
        turn = turn % #busy + 1
        local kind = busy[turn]
        local isSlow = isSlowNow( kind )
        local startedAt = now
        local didSome = ( not isSlow or kind.slowSecondsLeft > 0 ) and buildSome( kind )
        now = SysTime()
        if isSlow then kind.slowSecondsLeft = kind.slowSecondsLeft - ( now - startedAt ) end
        if not didSome then table.remove( busy, turn ) end

    end
end )
hook.Add( "Tick", "terminator_regions_build", buildTick )

--[[---
    regions.Register
    @desc Adds a kind, or updates it when its file's saved again, its chunks are kept.
    @param name string
    @param def table
        chunkSize, number, how big its chunks are. A new one drops what's built.
        isWanted, function( kind ), whether anyone's using it, nothing new's built while it's false.
        levelFor, function( kind, key ), how well a chunk could be built now, "full", or "coarse", it's built over once it could be full.
            Nil, it can't be yet, whatever it waits on calls regions.Wake.
        build, function( kind, chunk ), runs in a coroutine, yield often. chunk has its key, cx, cy, cz, minX, minY, minZ and level, put the rest on it.
            Returns a function that puts it in with the chunks already built, everything that changes one of those goes in there.
        consumers, function( kind ), optional, returns a list of Vectors, where chunks are needed, the nearest to one is built first.
            Without it they're built oldest first.
        rank, function( kind, key ), optional, in place of consumers, the lowest is built first. 0 or more.
        isSlow, function( kind, key ), optional, whether nobody's waiting on it. Those are built after the rest, at cfg.slowShare the speed.
    @return table, the kind
---]]
function regions.Register( name, def )
    local kind = regions.kinds[name]
    if not kind then
        kind = {
            name = name,
            chunks = {},
            queue = {},
            queued = {},
            settling = {},
            slowQueue = {},
            slowSecondsLeft = 0,
        }
        regions.kinds[name] = kind
        -- still queued when the timing report's printed, draining or not
        timing.CountOut( name .. " chunks queued", function() return #kind.queue + #kind.slowQueue end )
        timing.CountOut( name .. " chunks built", function() return table.Count( kind.chunks ) end )

    end
    if kind.chunkSize and kind.chunkSize ~= def.chunkSize then regions.Forget( kind ) end

    -- it's being built by the old build
    local lost = kind.building
    kind.building = nil
    if lost then queueBuild( kind, lost.key ) end

    kind.chunkSize = def.chunkSize
    kind.isWanted = def.isWanted
    kind.levelFor = def.levelFor
    kind.build = def.build
    kind.consumers = def.consumers
    kind.rank = def.rank
    kind.isSlow = def.isSlow
    kind.nextSort = 0
    return kind

end

--[[------------------------------------
    Forgetting
    what nobody's used in a while is dropped, a chunk a tick, a map's worth is a lot of memory
    3 striders had 150 MB of ground after an hour or two, most of it nowhere near them
--------------------------------------]]

--[[---
    regions.ForgetUnused
    @desc Looks for chunks nobody's used every 10 seconds, and has them dropped. The chunks can be anyone's, they don't have to be a kind's.
        regions.ForgetUnused( "crawler_forget", {
            built = kind.chunks,
            usedAt = crawler.usedAt, -- set usedAt[key] = CurTime() when it's used
            cfg = crawlerCfg, -- with a forgetAfter, in seconds
            forget = function( key ) regions.Remove( kind, key ) end,
        } )
    @param name string, called again with the same one, it's replaced
    @param def table
        built, table, [key] = anything, every chunk there is.
        usedAt, table, [key] = CurTime() it was last used. One that's not in there counts as used when it's first seen.
        cfg, table, read live, forgetAfter, and nearDistance if there's spots.
        forget, function( key ), drop it, and everything kept about it.
        spots, function(), optional, a list of Vectors, chunks within cfg.nearDistance of one are being used.
        centreOf, function( key ), x, y, z, only needed with spots.
        isOn, function(), optional, nothing's looked for while it's false.
        allInUse, function(), optional, every chunk counts as used while it's true.
        isBusy, function( key ), optional, it can't be dropped right now, eg it's being built. It's found again next time.
---]]
function regions.ForgetUnused( name, def )
    local built = def.built
    local usedAt = def.usedAt
    local unusedCfg = def.cfg
    local unused = {} -- keys to drop, one a tick, found again every pass

    local function isNear( key, spots )
        if #spots <= 0 then return false end
        local x, y, z = def.centreOf( key )
        local nearSqr = unusedCfg.nearDistance ^ 2
        for _, pos in ipairs( spots ) do
            if ( pos.x - x ) ^ 2 + ( pos.y - y ) ^ 2 + ( pos.z - z ) ^ 2 < nearSqr then return true end

        end
        return false

    end

    timer.Create( name, 10, 0, function()
        if def.isOn and not def.isOn() then return end

        table.Empty( unused )
        local now = CurTime()
        local allInUse = def.allInUse and def.allInUse()
        local spots = def.spots and def.spots() or {}
        for key in pairs( built ) do
            if usedAt[key] == nil or allInUse or isNear( key, spots ) then
                usedAt[key] = now

            elseif now - usedAt[key] >= unusedCfg.forgetAfter then
                unused[#unused + 1] = key

            end
        end
    end )

    local forgetOne = timing.Wrap( "regions forget unused", function()
        local key = table.remove( unused )
        if def.allInUse and def.allInUse() then return end
        -- it can have been used since it was found
        local lastUsed = usedAt[key]
        if not lastUsed or CurTime() - lastUsed < unusedCfg.forgetAfter then return end
        if def.isBusy and def.isBusy( key ) then return end
        def.forget( key )

    end )
    hook.Add( "Tick", name, function()
        if #unused > 0 then forgetOne() end

    end )
end

--[[------------------------------------
    Searching
    A* over nodes, any table with a pos, what's next to one is up to the kind
    local search = regions.StartSearch( goalPos )
    regions.Reach( search, first, 0 )
    local node, g = regions.NextNode( search ) -- the cheapest, then Reach everything next to it, and round again
    if not regions.CarryOn( search ) then ... end -- once a node
    regions.EndSearch( search )

    a search in a coroutine yields as it goes, so several can be part way at once, each has its own
    one can be left and carried on later too, it only ends at EndSearch
    the chunks can change while it's yielded, what it read stays whole
--------------------------------------]]

-- the tables are emptied and kept, a table per node would be garbage every search
-- one dropped part way, its coroutine killed, is never handed back, the collector has it
local searchPool = {}

local function newSearch()
    return {
        heapNodes = {}, -- a binary heap of nodes, by heapKeys, cheapest on top
        heapKeys = {},
        heapSize = 0,
        gScore = {},
        closed = {},
        cameFrom = {}, -- [node] = the node it was reached from
        cameBy = {}, -- [node] = whatever Reach was given, how it got there
        opened = 0,
        goalPos = nil,
        yields = false,
    }
end

--[[---
    regions.StartSearch
    @param goalPos Vector or nil, what the estimate's toward, in a straight line, so nothing can cost less than its length. Nil, it spreads out cheapest first.
    @return table, the search
---]]
function regions.StartSearch( goalPos )
    local search = table.remove( searchPool ) or newSearch()
    search.goalPos = goalPos
    search.yields = coroutine.running() ~= nil
    return search

end

--[[---
    regions.EndSearch
    @desc Hands a search back to be used again, whatever's needed off it has to be read first.
    @param search table
---]]
function regions.EndSearch( search )
    table.Empty( search.heapNodes )
    table.Empty( search.heapKeys )
    search.heapSize = 0
    table.Empty( search.gScore )
    table.Empty( search.closed )
    table.Empty( search.cameFrom )
    table.Empty( search.cameBy )
    search.opened = 0
    search.goalPos = nil
    searchPool[#searchPool + 1] = search

end

local function heapPush( search, node, key )
    local heapNodes, heapKeys = search.heapNodes, search.heapKeys
    local i = search.heapSize + 1
    search.heapSize = i
    while i > 1 do
        local parent = math_floor( i / 2 )
        if heapKeys[parent] <= key then break end
        heapNodes[i], heapKeys[i] = heapNodes[parent], heapKeys[parent]
        i = parent

    end
    heapNodes[i], heapKeys[i] = node, key

end

local function heapPop( search )
    local heapSize = search.heapSize
    if heapSize == 0 then return end

    local heapNodes, heapKeys = search.heapNodes, search.heapKeys
    local top = heapNodes[1]
    local lastNode, lastKey = heapNodes[heapSize], heapKeys[heapSize]
    heapNodes[heapSize] = nil
    heapSize = heapSize - 1
    search.heapSize = heapSize
    if heapSize == 0 then return top end

    local i = 1
    while true do
        local child = i * 2
        if child > heapSize then break end
        if child < heapSize and heapKeys[child + 1] < heapKeys[child] then child = child + 1 end
        if heapKeys[child] >= lastKey then break end
        heapNodes[i], heapKeys[i] = heapNodes[child], heapKeys[child]
        i = child

    end
    heapNodes[i], heapKeys[i] = lastNode, lastKey
    return top

end

--[[---
    regions.Reach
    @desc There's a way to node for g. Kept if it's the cheapest so far.
    @param search table
    @param node table
    @param g number, from the start
    @param previous any, the node it's reached from
    @param by any, how it got there, kept in search.cameBy
---]]
function regions.Reach( search, node, g, previous, by )
    if search.closed[node] then return end
    local gScore = search.gScore
    local known = gScore[node]
    if known and known <= g then return end

    gScore[node] = g
    search.cameFrom[node], search.cameBy[node] = previous, by
    local goalPos = search.goalPos
    heapPush( search, node, goalPos and g + node.pos:Distance( goalPos ) or g )

end

--[[---
    regions.NextNode
    @desc The cheapest node that's been reached and not been handed out yet.
    @param search table
    @return table or nil, nil when that's all of them
    @return number, what it costs to get there
---]]
function regions.NextNode( search )
    local closed = search.closed
    while true do
        local node = heapPop( search )
        if not node then return end
        if closed[node] then continue end

        closed[node] = true
        search.opened = search.opened + 1
        return node, search.gScore[node]

    end
end

--[[---
    regions.CarryOn
    @desc Lets everything else have a go, call it once a node.
        In a coroutine, a yield every searchPauseEvery nodes, and a PATHING one every searchYieldEvery, see AiCore.ThinkThreads.
        Outside one, a console command's, it runs straight through.
    @param search table
    @param stillWanted function or nil, asked after a yield
    @return bool, false when stillWanted says it's no longer wanted
---]]
function regions.CarryOn( search, stillWanted )
    if not search.yields then return true end
    local opened = search.opened
    if opened % cfg.searchYieldEvery == 0 then
        -- looked up here, autorun/server/terminator_aicore.lua loads after this file
        timing.Yield( terminator_Extras.BOT_COROUTINE_RESULTS.PATHING )

    elseif opened % cfg.searchPauseEvery == 0 then
        timing.Yield()

    else
        return true

    end
    return not stillWanted or stillWanted()

end

--[[------------------------------------
    Drawing
    a kind's debug view, on a timer of its own, once a second
--------------------------------------]]

regions.DrawSeconds = 1.05 -- a hair past the second between draws, so nothing flickers

local drawRange = 3000
local outlineColor = Color( 255, 255, 255, 60 )

local function centreOf( kind, chunk )
    local half = kind.chunkSize / 2
    return Vector( chunk.minX + half, chunk.minY + half, chunk.minZ + half )

end

local function drawBox( kind, chunk )
    local lo = Vector( chunk.minX, chunk.minY, chunk.minZ )
    local size = kind.chunkSize
    for axis = 1, 3 do
        -- the four edges along this axis
        for corner = 0, 3 do
            local a = Vector( lo )
            local u, v = axis % 3 + 1, ( axis + 1 ) % 3 + 1
            a[u] = a[u] + ( corner % 2 ) * size
            a[v] = a[v] + math_floor( corner / 2 ) * size
            local b = Vector( a )
            b[axis] = b[axis] + size
            debugoverlay.Line( a, b, regions.DrawSeconds, outlineColor, true )

        end
    end
end

-- the built chunk you're looking at, or the one you're in, nil when neither's built
local function lookedAt( kind, ply )
    local seen = kind.chunks[chunkKey( chunkAt( kind, ply:GetEyeTrace().HitPos ) )]
    return seen or kind.chunks[chunkKey( chunkAt( kind, ply:GetPos() ) )]

end

--[[---
    regions.DrawNear
    @desc Every built chunk near ply as a box, with the kind's own drawing in it.
    @param kind table
    @param ply Player
    @param draw function( kind, chunk, looked ), looked, it's the one they're looking at
    @param describe function( kind, chunk ), a line about it, shown on the one they're looking at
---]]
function regions.DrawNear( kind, ply, draw, describe )
    local pos = ply:GetPos()
    local looked = lookedAt( kind, ply )
    local most = math.ceil( drawRange / kind.chunkSize )
    local px, py, pz = chunkAt( kind, pos )
    for dx = -most, most do
        for dy = -most, most do
            for dz = -most, most do
                local chunk = kind.chunks[chunkKey( px + dx, py + dy, pz + dz )]
                if not chunk or centreOf( kind, chunk ):DistToSqr( pos ) > drawRange * drawRange then continue end

                drawBox( kind, chunk )
                draw( kind, chunk, chunk == looked )

            end
        end
    end

    if not looked then return end
    debugoverlay.Text( centreOf( kind, looked ), describe( kind, looked ), regions.DrawSeconds, false )

end
