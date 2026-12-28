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

local function packageModules(packagePatchRoot)
    local root = realpath(packagePatchRoot)
    package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path
    local schemaOk, schema = pcall(require, "config.schema")
    local yamlOk, yaml = pcall(require, "config.yaml")
    if not schemaOk or not yamlOk then
        error("cannot load packagepatch YAML modules from " .. root, 0)
    end
    return schema, yaml
end

local function packageFiles(root)
    local output = capture("find " .. quoteShell(root) ..
                               " -type f \\( -name pkg_config.yml -o -name dependencies.yml \\) -print0 2>/dev/null",
                           "package scan")
    local configs, dependencyFiles = {}, {}
    for path in output:gmatch("([^%z]+)%z") do
        if path:match("/pkg_config%.yml$") then
            configs[#configs + 1] = path
        else
            dependencyFiles[path] = true
        end
    end
    table.sort(configs)
    return configs, dependencyFiles
end

local function relativePath(root, path)
    local prefix = root .. "/"
    if path:sub(1, #prefix) ~= prefix then error("package config escaped package root", 0) end
    return path:sub(#prefix + 1)
end

local function validPackageId(value)
    if type(value) ~= "string" then return false end
    local category, name = value:match("^([^/]+)/([^/]+)$")
    if not category or not category:match("^[A-Za-z0-9][A-Za-z0-9._+%-]*$") then return false end
    return name:match("^[A-Za-z0-9][A-Za-z0-9._+%-]*$") ~= nil
end

local function readDependencies(path, yaml, packageId)
    local file = io.open(path, "rb")
    if not file then return {}, {} end
    local contents = file:read("*a")
    local closed = file:close()
    if not closed then error("cannot read dependency metadata " .. path, 0) end
    local ok, document = pcall(yaml.parse, contents)
    if not ok or not yaml.isMapping(document) then
        error("invalid dependency metadata " .. path .. ": " .. tostring(document), 0)
    end

    local allowed = {build_dependencies = true, runtime_dependencies = true}
    for key in pairs(document) do
        if not allowed[key] then error("unknown dependency metadata key " .. tostring(key), 0) end
    end
    local function parseList(key)
        local list = document[key]
        if list == nil then return {} end
        if not yaml.isSequence(list) then error(path .. ": " .. key .. " must be a sequence", 0) end
        local result, seen = {}, {}
        for _, dependency in ipairs(list) do
            if not validPackageId(dependency) then
                error(path .. ": invalid package identifier in " .. key, 0)
            end
            if dependency == packageId then error(path .. ": package depends on itself", 0) end
            if seen[dependency] then error(path .. ": duplicate dependency " .. dependency, 0) end
            seen[dependency] = true
            result[#result + 1] = dependency
        end
        table.sort(result)
        return result
    end
    return parseList("build_dependencies"), parseList("runtime_dependencies")
end

local function scan(root, schema, yaml)
    local entries = {}
    local seen = {}
    local configs, dependencyFiles = packageFiles(root)
    local usedDependencyFiles = {}
    for _, configPath in ipairs(configs) do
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
        local dependencyPath = configPath:gsub("/pkg_config%.yml$", "/dependencies.yml")
        usedDependencyFiles[dependencyPath] = true
        local buildDependencies, runtimeDependencies = readDependencies(dependencyPath, yaml, id)
        entries[#entries + 1] = {
            category = category,
            name = config.name,
            version = config.version,
            description = config.description,
            upstream_commit = config.upstream.commit,
            build_dependencies = buildDependencies,
            runtime_dependencies = runtimeDependencies
        }
    end
    for path in pairs(dependencyFiles) do
        if not usedDependencyFiles[path] then
            error("dependency metadata has no matching pkg_config.yml: " .. relativePath(root, path), 0)
        end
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
    local lines = {"schema: 2", "packages:"}
    if #entries == 0 then
        lines[2] = "packages: []"
    else
        for _, entry in ipairs(entries) do
            lines[#lines + 1] = "  - category: " .. quoteYaml(entry.category)
            lines[#lines + 1] = "    name: " .. quoteYaml(entry.name)
            lines[#lines + 1] = "    version: " .. quoteYaml(entry.version)
            lines[#lines + 1] = "    description: " .. quoteYaml(entry.description)
            lines[#lines + 1] = "    upstream_commit: " .. quoteYaml(entry.upstream_commit)
            local function renderList(values)
                local quoted = {}
                for _, value in ipairs(values) do quoted[#quoted + 1] = quoteYaml(value) end
                return "[" .. table.concat(quoted, ", ") .. "]"
            end
            lines[#lines + 1] = "    build_dependencies: " .. renderList(entry.build_dependencies)
            lines[#lines + 1] = "    runtime_dependencies: " .. renderList(entry.runtime_dependencies)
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
    local schema, yaml = packageModules(packagePatchRoot)
    local entries = scan(root, schema, yaml)
    local contents = render(entries)
    writeAtomic(outputPath, contents)
    return #entries, contents
end

function M.scan(packageRoot, packagePatchRoot)
    local root = realpath(packageRoot)
    local schema, yaml = packageModules(packagePatchRoot)
    return scan(root, schema, yaml)
end

function M.render(entries)
    return render(entries)
end

return M
