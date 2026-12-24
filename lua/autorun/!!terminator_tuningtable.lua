-- the !! sorts it before every other autorun, tuning tables are made with it as files load, the big vehicles' and the path follower's
terminator_Extras = terminator_Extras or {}

--[[------------------------------------
    Name: terminator_Extras.TuningTable
    Desc: Makes holder[key] a tuning table, or refills the one already there, so every file holding it sees the new numbers.
        local cannonCfg = terminator_Extras.TuningTable( gunship, "BellyCannonCfg", { ... } )
        Built fresh instead, saving the file makes a new table, and every other file keeps reading the old one.
        Takes values' metatable if it has one, eg wounds.Cfg's defaults, otherwise keeps the table's own.
    Arg1: table | holder | What the table hangs off, kept across autorefresh.
    Arg2: any | key |
    Arg3: table | values | A fresh table.
    Ret1: table | holder[key], the same table every time
--]]------------------------------------
function terminator_Extras.TuningTable( holder, key, values )
    local tbl = holder[key] or {}
    table.Empty( tbl )
    for k, value in pairs( values ) do tbl[k] = value end
    -- a file holding it may have given it defaults after, the strider's Damage gets wounds.Cfg's in sv_striderstanding.lua
    -- clearing them, saving the cfg file broke every strider out
    local meta = getmetatable( values )
    if meta then setmetatable( tbl, meta ) end
    holder[key] = tbl
    return tbl

end
