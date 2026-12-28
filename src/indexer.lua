-- Copyright (C) 2026 Xyragen
-- Proprietary Software
-- All Rights Reserved.
--
-- Use of this software is permitted only as authorized
-- under an applicable license agreement.
--
-- Unauthorized copying, modification, or redistribution
-- of the source code is prohibited.

local M = {}

local function quoteShell(value)
    assert(type(value) == "string" and not value:find("%z"), "invalid shell argument")
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function capture(command, label)
    local pipe = assert(io.popen(command, "r"))
    local output = pipe:read("*a")
    local ok, kind, code = pipe:close()
    local status = type(ok) == "number" and ok or (ok and (code or 0) or (code or 1))
    if status ~= 0 then error(label .. " failed", 0) end
    return output
end

local function realpath(path)
    if path == "" or path:find("[%z\r\n]") then
        error("path is empty or contains a control character", 0)
    end
    local resolved = capture("realpath -- " .. quoteShell(path) .. " 2>/dev/null", "realpath")
    return resolved:gsub("[\r\n]+$", "")
end

local function packageSchema(packagePatchRoot)
    local root = realpath(packagePatchRoot)
    package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path
    local ok, schema = pcall(require, "config.schema")
    if not ok then error("cannot load packagepatch schema from " .. root, 0) end
    return schema
end

local function packageFiles(root)
    local output = capture("find " .. quoteShell(root) ..
                               " -type f -name pkg_config.yml -print0 2>/dev/null",
                           "package scan")
    local files = {}
    for path in output:gmatch("([^%z]+)%z") do files[#files + 1] = path end
    table.sort(files)
    return files
end

local function relativePath(root, path)
    local prefix = root .. "/"
    if path:sub(1, #prefix) ~= prefix then error("package config escaped package root", 0) end
    return path:sub(#prefix + 1)
end

local function scan(root, schema)
    local entries = {}
    local seen = {}
    for _, configPath in ipairs(packageFiles(root)) do
        local relative = relativePath(root, configPath)
        local category, directoryName = relative:match("^([^/]+)/([^/]+)/pkg_config%.yml$")
        if not category then
            error("package config must be under category/name: " .. relative, 0)
        end

        local ok, config = pcall(schema.loadFile, configPath, {mode = "locked"})
        if not ok then error("invalid package config " .. relative .. ": " .. tostring(config), 0) end
        if config.name ~= directoryName then
            error("package name does not match directory: " .. relative, 0)
        end
        local id = category .. "/" .. config.name
        if seen[id] then error("duplicate package " .. id, 0) end
        seen[id] = true
        entries[#entries + 1] = {
            category = category,
            name = config.name,
            version = config.version,
            description = config.description,
            upstream_commit = config.upstream.commit
        }
    end
    table.sort(entries, function(left, right)
        if left.category == right.category then return left.name < right.name end
        return left.category < right.category
    end)
    return entries
end

local function quoteYaml(value)
    if type(value) ~= "string" then error("index values must be strings", 0) end
    if value:find("[%z\1-\8\11\12\14-\31]") then
        error("index value contains an unsupported control character", 0)
    end
    value = value:gsub("\\", "\\\\")
                 :gsub('"', '\\"')
                 :gsub("\n", "\\n")
                 :gsub("\r", "\\r")
                 :gsub("\t", "\\t")
    return '"' .. value .. '"'
end

local function render(entries)
    local lines = {"schema: 1", "packages:"}
    if #entries == 0 then
        lines[2] = "packages: []"
    else
        for _, entry in ipairs(entries) do
            lines[#lines + 1] = "  - category: " .. quoteYaml(entry.category)
            lines[#lines + 1] = "    name: " .. quoteYaml(entry.name)
            lines[#lines + 1] = "    version: " .. quoteYaml(entry.version)
            lines[#lines + 1] = "    description: " .. quoteYaml(entry.description)
            lines[#lines + 1] = "    upstream_commit: " .. quoteYaml(entry.upstream_commit)
        end
    end
    return table.concat(lines, "\n") .. "\n"
end

local function writeAtomic(path, contents)
    local temporary = path .. ".tmp." .. tostring(os.time()) .. "." .. tostring(math.random(1, 2147483646))
    local file, openError = io.open(temporary, "wb")
    if not file then error("cannot create index temporary file: " .. tostring(openError), 0) end
    local ok, writeError = file:write(contents)
    local closeOk, closeError = file:close()
    if not ok or not closeOk then
        os.remove(temporary)
        error("cannot write index: " .. tostring(writeError or closeError), 0)
    end
    local renamed, renameError = os.rename(temporary, path)
    if not renamed then
        os.remove(temporary)
        error("cannot replace index: " .. tostring(renameError), 0)
    end
end

function M.build(packageRoot, outputPath, packagePatchRoot)
    local root = realpath(packageRoot)
    local schema = packageSchema(packagePatchRoot)
    local entries = scan(root, schema)
    local contents = render(entries)
    writeAtomic(outputPath, contents)
    return #entries, contents
end

function M.scan(packageRoot, packagePatchRoot)
    local root = realpath(packageRoot)
    return scan(root, packageSchema(packagePatchRoot))
end

function M.render(entries)
    return render(entries)
end

return M
