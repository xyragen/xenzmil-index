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
local testDir = scriptPath:match("^(.*)/[^/]+$") or "."
local root = testDir .. "/.."
package.path = root .. "/src/?.lua;" .. package.path

local packagePatchRoot = os.getenv("PACKAGEPATCH_ROOT") or root .. "/../../pakpatch"
package.path = packagePatchRoot .. "/src/?.lua;" .. packagePatchRoot .. "/src/?/init.lua;" .. package.path
local schema = require("config.schema")
local yaml = require("config.yaml")
local indexer = require("indexer")

local function shellQuote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function run(command)
    local ok, _, code = os.execute(command)
    local status = type(ok) == "number" and ok or (ok and (code or 0) or (code or 1))
    assert(status == 0, "command failed: " .. command)
end

local function write(path, contents)
    local file = assert(io.open(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = file:read("*a")
    assert(file:close())
    return contents
end

local function packageConfig(name, version, description, commit)
    local config = schema.normalize({
        name = name,
        version = version,
        description = description,
        upstream = {url = "https://example.invalid/" .. name .. ".git", commit = commit},
        overlay = {target_version = version, target_commit = commit}
    }, {mode = "locked"})
    return schema.dump(config)
end

local temporaryRoot = os.tmpname()
os.remove(temporaryRoot)
local ok, err = pcall(function()
    run("mkdir -p " .. shellQuote(temporaryRoot .. "/drivers/zeta") .. " " ..
        shellQuote(temporaryRoot .. "/sys-apps/alpha"))
    local commitA = string.rep("a", 40)
    local commitZ = string.rep("f", 40)
    write(temporaryRoot .. "/drivers/zeta/pkg_config.yml",
          packageConfig("zeta", "2.0", "quote: \" and newline\nnext", commitZ))
    write(temporaryRoot .. "/sys-apps/alpha/pkg_config.yml",
          packageConfig("alpha", "1.0", "alpha package", commitA))
    write(temporaryRoot .. "/drivers/zeta/dependencies.yml",
          "build_dependencies: [sys-devel/meson, sys-devel/ninja]\n" ..
          "runtime_dependencies: [sys-libs/glibc]\n")

    local entries = indexer.scan(temporaryRoot, packagePatchRoot)
    assert(#entries == 2, "package count mismatch")
    assert(entries[1].category == "drivers" and entries[1].name == "zeta", "sort order mismatch")
    assert(entries[2].category == "sys-apps" and entries[2].name == "alpha", "sort order mismatch")
    local output = indexer.render(entries)
    local parsed = yaml.parse(output)
    assert(yaml.isMapping(parsed), "index output is not a YAML mapping")
    assert(parsed.schema == 2 and #parsed.packages == 2, "index output fields mismatch")
    assert(parsed.packages[1].description == "quote: \" and newline\nnext", "description escaping failed")
    assert(parsed.packages[1].build_dependencies[1] == "sys-devel/meson", "build dependency parse failed")
    assert(parsed.packages[1].runtime_dependencies[1] == "sys-libs/glibc", "runtime dependency parse failed")
    assert(output == indexer.render(entries), "index output is not deterministic")
    local outputPath = temporaryRoot .. "/index.yml"
    local count, written = indexer.build(temporaryRoot, outputPath, packagePatchRoot)
    assert(count == 2 and written == output and read(outputPath) == output, "index write failed")

    local invalidDirectory = temporaryRoot .. "/drivers/wrong"
    run("mkdir -p " .. shellQuote(invalidDirectory))
    write(invalidDirectory .. "/pkg_config.yml",
          packageConfig("different", "1", "bad", commitA))
    write(outputPath, "previous index\n")
    local failed = pcall(indexer.build, temporaryRoot, outputPath, packagePatchRoot)
    assert(not failed, "package name and directory mismatch was accepted")
    assert(read(outputPath) == "previous index\n", "failed scan replaced the previous index")
end)

run("rm -rf " .. shellQuote(temporaryRoot))
if not ok then
    io.stderr:write(tostring(err) .. "\n")
    os.exit(1)
end
io.write("indexer tests passed\n")
