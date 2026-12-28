-- Copyright (C) 2026 Xyragen
-- Proprietary Software
-- All Rights Reserved.
--
-- Use of this software is permitted only as authorized
-- under an applicable license agreement.
--
-- Unauthorized copying, modification, or redistribution
-- of the source code is prohibited.

local scriptPath = debug.getinfo(1, "S").source:sub(2)
local scriptDir = scriptPath:match("^(.*)/[^/]+$") or "."
package.path = scriptDir .. "/../src/?.lua;" .. package.path

local indexer = require("indexer")

local function usage()
    io.stderr:write("usage: lua indexPackages.lua <package-root> [output.yml] [packagepatch-root]\n")
end

local packageRoot = arg[1]
if packageRoot == "--help" then
    io.write("usage: lua indexPackages.lua <package-root> [output.yml] [packagepatch-root]\n")
    os.exit(0)
end
if not packageRoot then
    usage()
    os.exit(2)
end

local outputPath = arg[2] or (scriptDir .. "/../index.yml")
local packagePatchRoot = arg[3] or os.getenv("PACKAGEPATCH_ROOT") or (scriptDir .. "/../../pakpatch")
local ok, countOrError = pcall(indexer.build, packageRoot, outputPath, packagePatchRoot)
if not ok then
    io.stderr:write("indexPackages: " .. tostring(countOrError) .. "\n")
    os.exit(1)
end
io.write("indexed " .. tostring(countOrError) .. " packages into " .. outputPath .. "\n")
os.exit(0)
