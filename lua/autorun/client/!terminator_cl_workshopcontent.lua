
-- client half of autorun/server/terminator_workshopcontent.lua, downloads and mounts workshop content
--     terminator_Extras.AddOnDemandWorkshop( "174117071" ) -- mounts it for just this client
-- ENT.MyWorkshopContentIds on a terminator nextbot does the same when one's made clientside, while terminator_myworkshopcontentids_ondemand is on
-- the server's ids come in by net, terminator_Extras.SetOnDemandWorkshop's by NW2, all through the same queue

terminator_Extras = terminator_Extras or {}

local developerVar = GetConVar( "developer" )

local function isDeveloping()
    return developerVar:GetInt() > 0

end

local function devPrint( ... )
    if not isDeveloping() then return end
    permaPrint( ... )

end

-- id -> true
terminator_Extras.onDemandWorkshopIds = terminator_Extras.onDemandWorkshopIds or {}
local onDemandIds = terminator_Extras.onDemandWorkshopIds


-- FIXING MATERIALS --
-- anything that called Material() before its content was mounted is stuck holding an error material, eg killicons made at startup
-- so every error material gets recorded here, and fixed in place once content mounts
-- this has to be in place before they're made, hence autorun

terminator_Extras.invalidMats = terminator_Extras.invalidMats or {}
local invalidMats = terminator_Extras.invalidMats
terminator_Extras.oldMaterial = terminator_Extras.oldMaterial or Material
local oldMaterial = terminator_Extras.oldMaterial

-- the material Material() gave back -> the name it was asked for. weak, most get thrown away
terminator_Extras.missingVmts = terminator_Extras.missingVmts or setmetatable( {}, { __mode = "k" } )
local missingVmts = terminator_Extras.missingVmts

-- Material( "Foo\\bar" ) and a mounted "materials/foo/bar.vmt" are the same material
-- pngs keep their extension, they're a different material to a vmt of the same name
local function normalizeMatName( name )
    name = string.lower( string.Replace( name, "\\", "/" ) )
    name = string.gsub( name, "^materials/", "" )
    name = string.gsub( name, "%.vmt$", "" )
    return name

end

-- ... is whatever Material() returned, passed back untouched
local function recordIfError( name, params, ... )
    local mat = ...
    if not isstring( name ) then return ... end
    if not mat or not mat:IsError() then return ... end

    -- a missing vmt gives back the one error material every missing vmt shares, fixing that in place would retexture all of them
    -- so those get swapped out instead, see SWAPPING MISSING VMTS
    -- missing pngs get a material of their own
    if mat:GetName() == "___error" then
        missingVmts[mat] = name
        return ...

    end

    local key = normalizeMatName( name )
    if not invalidMats[key] then
        invalidMats[key] = { name = name, mat = mat, params = params }

    end
    return ...

end

function Material( ... )
    local name, params = ...
    return recordIfError( name, params, oldMaterial( ... ) )

end

-- SetShader does nothing, so to keeps its own shader, eg a png's UnlitGeneric can't become VertexLitGeneric
local function copyMaterialParams( from, to )
    for key, value in pairs( from:GetKeyValues() ) do
        if isnumber( value ) then
            if math.floor( value ) == value then
                to:SetInt( key, value )

            else
                to:SetFloat( key, value )

            end
        elseif isvector( value ) then
            to:SetVector( key, value )

        elseif ismatrix( value ) then
            to:SetMatrix( key, value )

        elseif isstring( value ) then
            to:SetString( key, value )

        elseif TypeID( value ) == TYPE_TEXTURE then
            to:SetTexture( key, value )

        end
    end
end

local function fixBrokeMaterials( stuffMounted )
    local materialsMounted = {}
    for _, mountedName in ipairs( stuffMounted ) do
        if string.StartsWith( mountedName, "materials/" ) then
            table.insert( materialsMounted, mountedName )

        end
    end

    devPrint( "terminator_Extras: trying to fix " .. #materialsMounted .. " materials" )

    if isDeveloping() then
        permaPrint( "terminator_Extras: workshop content mounted" )
        PrintTable( materialsMounted )
        for _, matData in pairs( invalidMats ) do
            permaPrint( matData.name )

        end
    end

    for _, mountedName in ipairs( materialsMounted ) do
        local key = normalizeMatName( mountedName )
        local matData = invalidMats[key]
        if not matData then continue end

        local nameToTry = string.gsub( mountedName, "^materials/", "" )
        local tempMat = oldMaterial( nameToTry, matData.params )
        if tempMat:IsError() then
            devPrint( "terminator_Extras: " .. nameToTry .. " FAILFIX 1" )
            continue

        end

        devPrint( "terminator_Extras: fixing material " .. matData.name .. " with " .. nameToTry )
        -- the broken material is what everything's holding, so it gets the real one's params, not replaced
        copyMaterialParams( tempMat, matData.mat )
        matData.mat:Recompute()
        invalidMats[key] = nil
        devPrint( "terminator_Extras: " .. matData.name .. " fixed!" )

    end
end


-- TEXTURES ASKED FOR TOO EARLY --
-- a texture asked for before its content mounts is stuck missing, asking again after doesn't help
-- so missing ones get the checkerboard by its own name instead, it looks the same, and the real one never gets stuck

local matMeta = FindMetaTable( "IMaterial" )
terminator_Extras.oldCreateMaterial = terminator_Extras.oldCreateMaterial or CreateMaterial
terminator_Extras.oldSetTexture = terminator_Extras.oldSetTexture or matMeta.SetTexture
terminator_Extras.oldGetRenderTarget = terminator_Extras.oldGetRenderTarget or GetRenderTarget
terminator_Extras.oldGetRenderTargetEx = terminator_Extras.oldGetRenderTargetEx or GetRenderTargetEx
local oldCreateMaterial = terminator_Extras.oldCreateMaterial
local oldSetTexture = terminator_Extras.oldSetTexture
local oldGetRenderTarget = terminator_Extras.oldGetRenderTarget
local oldGetRenderTargetEx = terminator_Extras.oldGetRenderTargetEx

local checkerboard = "error"

-- no $envmap, those can be made by the map
local textureParams = {
    ["$basetexture"] = true,
    ["$basetexture2"] = true,
    ["$bumpmap"] = true,
    ["$bumpmap2"] = true,
    ["$normalmap"] = true,
    ["$detail"] = true,
    ["$envmapmask"] = true,
    ["$phongexponenttexture"] = true,
    ["$lightwarptexture"] = true,
    ["$selfillummask"] = true,
    ["$blendmodulatetexture"] = true,
}

-- name -> true, textures that are safe to ask for
terminator_Extras.safeTextures = terminator_Extras.safeTextures or {}
local safeTextures = terminator_Extras.safeTextures

-- material's name and param -> what it's waiting on
terminator_Extras.waitingTextures = terminator_Extras.waitingTextures or {}
local waitingTextures = terminator_Extras.waitingTextures

local function normalizeTexName( name )
    name = string.lower( string.Replace( name, "\\", "/" ) )
    name = string.gsub( name, "^materials/", "" )
    name = string.gsub( name, "%.vtf$", "" )
    return name

end

-- render targets never have a file, and would look missing
local function rememberRenderTarget( name )
    if not isstring( name ) then return end
    safeTextures[normalizeTexName( name )] = true

end

function GetRenderTarget( name, ... )
    rememberRenderTarget( name )
    return oldGetRenderTarget( name, ... )

end

function GetRenderTargetEx( name, ... )
    rememberRenderTarget( name )
    return oldGetRenderTargetEx( name, ... )

end

-- the name to wait on, or nil if it's fine to use
local function missingTexture( name )
    if not string.find( name, "[/\\]" ) then return end -- the engine's own, like _rt_fullframefb

    local key = normalizeTexName( name )
    if safeTextures[key] then return end
    if string.find( key, ".", 1, true ) then return end -- made from a png or the like

    if file.Exists( "materials/" .. key .. ".vtf", "GAME" ) then
        safeTextures[key] = true
        return

    end
    return key

end

local function textureNameOf( mat, param )
    local tex = mat:GetTexture( param )
    return tex and tex:GetName()

end

local function waitForTexture( mat, param, key )
    waitingTextures[mat:GetName() .. param] = {
        mat = mat,
        param = param,
        key = key,
        standIn = textureNameOf( mat, param ),
    }
end

function CreateMaterial( name, shader, data )
    if not istable( data ) then return oldCreateMaterial( name, shader, data ) end

    local missing
    for param, value in pairs( data ) do
        if isstring( param ) and isstring( value ) and textureParams[string.lower( param )] then
            local key = missingTexture( value )
            if key then
                missing = missing or {}
                missing[param] = key

            end
        end
    end
    if not missing then return oldCreateMaterial( name, shader, data ) end

    -- a copy, the table's the caller's
    local withStandIns = {}
    for param, value in pairs( data ) do
        withStandIns[param] = missing[param] and checkerboard or value

    end

    local mat = oldCreateMaterial( name, shader, withStandIns )
    for param, key in pairs( missing ) do
        waitForTexture( mat, param, key )

    end
    return mat

end

-- can run every frame, so it's straight through when it's given a texture, not a name
function matMeta:SetTexture( param, texture )
    if not isstring( texture ) then return oldSetTexture( self, param, texture ) end

    local key = missingTexture( texture )
    if not key then return oldSetTexture( self, param, texture ) end

    oldSetTexture( self, param, checkerboard )
    waitForTexture( self, param, key )

end

local function giveWaitingTextures( stuffMounted )
    local mounted = {}
    for _, mountedName in ipairs( stuffMounted ) do
        if string.EndsWith( mountedName, ".vtf" ) then
            mounted[normalizeTexName( mountedName )] = true

        end
    end

    for id, waiting in pairs( waitingTextures ) do
        if not mounted[waiting.key] then continue end
        waitingTextures[id] = nil

        -- it was given something else since
        if textureNameOf( waiting.mat, waiting.param ) ~= waiting.standIn then continue end

        oldSetTexture( waiting.mat, waiting.param, waiting.key )
        waiting.mat:Recompute()
        devPrint( "terminator_Extras: gave " .. waiting.mat:GetName() .. " its " .. waiting.param .. ", " .. waiting.key )

    end
end


-- SWAPPING MISSING VMTS --
-- addons save what Material() gives them, so one that asked too early holds the error material forever
-- once the real one mounts, anything done with the saved one gets done with the real one instead

terminator_Extras.swappedVmts = terminator_Extras.swappedVmts or setmetatable( {}, { __mode = "k" } )
local swappedVmts = terminator_Extras.swappedVmts

local function swapFirstArg( tbl, funcName )
    local old = tbl[funcName]
    tbl[funcName] = function( mat, ... )
        return old( swappedVmts[mat] or mat, ... )

    end
end

-- these are really hot, so they're left alone until there's something to swap
local function startSwapping()
    if terminator_Extras.swappingVmts then return end
    terminator_Extras.swappingVmts = true

    swapFirstArg( render, "SetMaterial" )
    swapFirstArg( render, "MaterialOverride" )
    swapFirstArg( render, "ModelMaterialOverride" )
    swapFirstArg( surface, "SetMaterial" )

    -- SetFloat, IsError, and so on
    for funcName, func in pairs( matMeta ) do
        if isfunction( func ) and not string.StartsWith( funcName, "__" ) then
            swapFirstArg( matMeta, funcName )

        end
    end
end

local function swapMissingVmts( stuffMounted )
    local mounted = {}
    for _, mountedName in ipairs( stuffMounted ) do
        if string.EndsWith( mountedName, ".vmt" ) then
            mounted[normalizeMatName( mountedName )] = true

        end
    end

    for mat, name in pairs( missingVmts ) do
        if not mounted[normalizeMatName( name )] then continue end

        local real = oldMaterial( name )
        if real:IsError() then continue end

        missingVmts[mat] = nil
        swappedVmts[mat] = real
        startSwapping()
        devPrint( "terminator_Extras: swapped in " .. name )

    end
end


-- DOWNLOADING --
-- one download at a time, each id only ever tried once

local contentTried = {}
local contentTodo = {}
local nextThink = 0
local downloading
local downloadGivesUpAt = 0

-- a callback that never comes would hold up the queue forever
-- generous, a big addon on a slow connection takes a while
local downloadTimeout = 120

local function tryDoingContent()
    local cur = CurTime()
    if downloading and downloadGivesUpAt > cur then return end
    if nextThink > cur then return end
    if #contentTodo <= 0 then return true end -- all done

    local currContent = table.remove( contentTodo, 1 )
    if contentTried[currContent] then return end

    -- only attempt once, tried count based approach, was too fragile
    contentTried[currContent] = true
    downloading = true
    downloadGivesUpAt = cur + downloadTimeout
    nextThink = cur + 0.1

    MsgN( "terminator_Extras: mounting " .. currContent )
    steamworks.DownloadUGC( currContent, function( path )
        downloading = nil
        nextThink = CurTime() + 0.1

        if not path then return end
        local succeeded, stuffMounted = game.MountGMA( path )

        if not succeeded then return end
        MsgN( "terminator_Extras: successfully mounted " .. currContent )

        if not stuffMounted then return end
        giveWaitingTextures( stuffMounted ) -- first, the other two can use these textures
        fixBrokeMaterials( stuffMounted )
        swapMissingVmts( stuffMounted )

    end )
end

local downloadVar = CreateClientConVar( "terminator_workshopcontent_download", 1, true, false, "Download and mount workshop content the server or bots need? Without it some models and materials may be missing.", 0, 1 )

local function queueContent( id )
    if not downloadVar:GetBool() then return end
    if contentTried[id] then return end
    table.insert( contentTodo, id )

    hook.Add( "Think", "terminator_WorkshopContent", function()
        local allDone = tryDoingContent()
        if allDone then hook.Remove( "Think", "terminator_WorkshopContent" ) return end

    end )
end

local function requireId( id )
    onDemandIds[id] = true
    queueContent( id )

end

-- opting back in gets what was skipped
cvars.AddChangeCallback( "terminator_workshopcontent_download", function( _, _, new )
    if tobool( new ) ~= true then return end
    for id in pairs( onDemandIds ) do
        queueContent( id )

    end
end, "terminator_WorkshopContent" )


-- WHERE IDS COME FROM --

-- terminator_Extras.AddOnDemandWorkshop, serverside
net.Receive( "terminator_workshopcontent", function()
    local count = net.ReadUInt( 16 )
    for _ = 1, count do
        requireId( net.ReadString() )

    end
end )

-- terminator_Extras.SetOnDemandWorkshop, arrives with the ent
hook.Add( "EntityNetworkedVarChanged", "terminator_WorkshopContent", function( _, name, _, ids )
    if name ~= "term_OnDemandWorkshop" then return end
    if not ids or ids == "" then return end

    for _, id in ipairs( string.Explode( ",", ids ) ) do
        requireId( id )

    end
end )

-- ENT.MyWorkshopContentIds is read by the terminator nextbot's own Initialize


-- PUBLIC --

function terminator_Extras.AddOnDemandWorkshop( id )
    requireId( id )

end

-- can't unmount, this only stops it being required
function terminator_Extras.RemoveOnDemandWorkshop( id )
    onDemandIds[id] = nil

end

function terminator_Extras.IsOnDemandWorkshop( id )
    return onDemandIds[id] == true

end
