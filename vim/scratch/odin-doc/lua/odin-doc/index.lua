-- Builds, caches and queries the documentation index.

local config = require("odin-doc.config")
local parser = require("odin-doc.parser")

local M = {}

local FORMAT = 3

local state = {
  data = nil, -- { version, root, packages[] } + lookup tables
  building = false,
  waiters = {},
}

local function notify(msg, level)
  vim.schedule(function()
    vim.notify(msg, level or vim.log.levels.INFO, { title = "odin-doc" })
  end)
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function write_file(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

--- `odin root`, `odin version` and the collections to index.
local function environment()
  local opts = config.options
  local ok, res = pcall(function()
    return vim.system({ opts.odin, "root" }, { text = true }):wait()
  end)
  if not ok or res.code ~= 0 then
    return nil, ("could not run `%s root`"):format(opts.odin)
  end
  local root = vim.fs.normalize(vim.trim(res.stdout))
  local ver = vim.system({ opts.odin, "version" }, { text = true }):wait()
  local version = vim.trim(ver.stdout or ""):gsub("^odin version%s*", "")

  local cols = {}
  local seen = {}
  local function add(name, path)
    path = vim.fs.normalize(vim.fn.expand(path))
    if not seen[name] and vim.fn.isdirectory(path) == 1 then
      seen[name] = true
      cols[#cols + 1] = { name = name, path = path }
    end
  end
  for _, name in ipairs({ "base", "core", "vendor" }) do
    add(name, root .. "/" .. name)
  end
  local user = {}
  for name, path in pairs(opts.collections or {}) do
    user[#user + 1] = { name, path }
  end
  table.sort(user, function(a, b)
    return a[1] < b[1]
  end)
  for _, c in ipairs(user) do
    seen[c[1]] = nil -- user may override a default path
    for i, existing in ipairs(cols) do
      if existing.name == c[1] then
        table.remove(cols, i)
        break
      end
    end
    add(c[1], c[2])
  end
  return { root = root, version = version, collections = cols }
end

local function cache_path(env)
  -- built by hand: JSON object key order is not stable between processes
  local parts = { tostring(FORMAT), env.version, table.concat(config.options.skip_dirs, ",") }
  for _, c in ipairs(env.collections) do
    parts[#parts + 1] = c.name .. "=" .. c.path
  end
  local key = table.concat(parts, "\n")
  local hash = vim.fn.sha256(key):sub(1, 12)
  local ver = env.version:gsub("[^%w%-%.]", "_")
  return ("%s/index-%s-%s.json"):format(config.options.cache_dir, ver, hash)
end

--- Directories (with import paths) that contain .odin files.
local function discover(collections)
  local skip = {}
  for _, d in ipairs(config.options.skip_dirs) do
    skip[d] = true
  end
  local function skipped(name)
    return skip[name] or name:sub(1, 1) == "_" or name:sub(1, 1) == "."
  end
  local found = {}
  for _, col in ipairs(collections) do
    local dirs = {}
    local function check(dir, rel)
      if dirs[dir] then
        return
      end
      dirs[dir] = true
      found[#found + 1] = {
        dir = dir,
        collection = col.name,
        import = rel == "" and col.name or (col.name .. ":" .. rel),
      }
    end
    for name, type in vim.fs.dir(col.path, {
      depth = 64,
      skip = function(dname)
        return not skipped(vim.fs.basename(dname))
      end,
    }) do
      if type == "file" and name:match("%.odin$") then
        local reldir = vim.fs.dirname(name)
        reldir = reldir == "." and "" or reldir
        local skip_it = false
        for part in reldir:gmatch("[^/]+") do
          if skipped(part) then
            skip_it = true
            break
          end
        end
        if not skip_it then
          check(reldir == "" and col.path or (col.path .. "/" .. reldir), reldir)
        end
      end
    end
  end
  table.sort(found, function(a, b)
    return a.import < b.import
  end)
  return found
end

-- Packages the compiler refuses to document (base:builtin, base:intrinsics)
-- are plain source files marked "purely for documentation".
local function parse_doc_only(dir)
  for name, type in vim.fs.dir(dir) do
    if type == "file" and name:match("%.odin$") then
      local text = read_file(dir .. "/" .. name)
      if text and text:sub(1, 200):find("purely for documentation", 1, true) then
        return parser.parse_source(text, name)
      end
    end
  end
end

-- `odin doc` prints nothing for some packages (base:runtime) unless they are
-- reached as a dependency, so document a stub importing it with -all-packages.
local function doc_via_stub(task, env, cb)
  -- cb(pkg) on success, cb(nil) otherwise
  local stub = vim.fn.tempname() .. "-odin-doc-stub"
  vim.fn.mkdir(stub, "p")
  write_file(stub .. "/stub.odin", ('package odin_doc_stub\nimport _p "%s"\n'):format(task.import))
  local cmd = { config.options.odin, "doc", stub, "-all-packages" }
  for _, c in ipairs(env.collections) do
    if c.name ~= "base" and c.name ~= "core" and c.name ~= "vendor" then
      cmd[#cmd + 1] = ("-collection:%s=%s"):format(c.name, c.path)
    end
  end
  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      vim.fn.delete(stub, "rf")
    end)
    if res.code == 0 then
      for _, pkg in ipairs(parser.parse(res.stdout or "")) do
        if pkg.dir and vim.fs.normalize(pkg.dir) == task.dir then
          return cb(pkg)
        end
      end
    end
    cb(nil)
  end)
end

-- Platform-specific packages only type check for their own target.
local TARGET_HINTS = {
  { "darwin", "darwin_arm64" },
  { "kqueue", "darwin_arm64" },
  { "freebsd", "freebsd_amd64" },
  { "openbsd", "openbsd_amd64" },
  { "netbsd", "netbsd_amd64" },
  { "haiku", "haiku_amd64" },
  { "windows", "windows_amd64" },
  { "win32", "windows_amd64" },
  { "wasi", "wasi_wasm32" },
  { "wasm", "js_wasm32" },
  { "js", "js_wasm32" },
}
local FALLBACK_TARGETS = { "darwin_arm64", "windows_amd64", "freebsd_amd64", "js_wasm32" }

local function retry_targets(import)
  local targets, seen = {}, {}
  for _, h in ipairs(TARGET_HINTS) do
    if import:find(h[1], 1, true) and not seen[h[2]] then
      seen[h[2]] = true
      targets[#targets + 1] = h[2]
    end
  end
  for _, t in ipairs(FALLBACK_TARGETS) do
    if not seen[t] then
      targets[#targets + 1] = t
    end
  end
  return targets
end

local function document(task, env, cb)
  local targets = retry_targets(task.import)
  local attempt = 0
  local run
  local function next_target()
    attempt = attempt + 1
    if targets[attempt] then
      return run(targets[attempt])
    end
    cb(nil)
  end
  function run(target)
    local cmd = { config.options.odin, "doc", task.dir }
    if target then
      cmd[#cmd + 1] = "-target:" .. target
    end
    vim.system(cmd, { text = true }, function(res)
      local out = res.stdout or ""
      if res.code == 0 then
        -- a nameless `package ` means every file was excluded for this target
        local pkg = parser.parse(out)[1]
        if pkg then
          return cb(pkg)
        end
      end
      if not target then
        local pkg = parse_doc_only(task.dir)
        if pkg then
          return cb(pkg)
        end
        if res.code == 0 and vim.trim(out) == "" then
          -- vim.fn is not allowed in this fast callback
          return vim.schedule(function()
            doc_via_stub(task, env, function(pkg)
              if pkg then
                return cb(pkg)
              end
              next_target()
            end)
          end)
        end
      end
      next_target()
    end)
  end
  run(nil)
end

-- Cache layout: entries as arrays, which decodes about twice as fast.
local FIELDS = { "name", "kind", "sig", "doc", "file", "offset", "line" }

function M.pack(data)
  local packages = {}
  for i, pkg in ipairs(data.packages) do
    local entries = {}
    for j, e in ipairs(pkg.entries) do
      local row = {}
      for k, f in ipairs(FIELDS) do
        local v = e[f]
        if v == nil then
          v = false
        end
        row[k] = v
      end
      entries[j] = row
    end
    packages[i] = {
      name = pkg.name, import = pkg.import, collection = pkg.collection,
      dir = pkg.dir, doc = pkg.doc, files = pkg.files, entries = entries,
    }
  end
  return { format = data.format, version = data.version, root = data.root, packages = packages }
end

function M.unpack(data)
  for _, pkg in ipairs(data.packages) do
    local entries = pkg.entries
    for j = 1, #entries do
      local r = entries[j]
      entries[j] = {
        name = r[1],
        kind = r[2],
        sig = r[3],
        doc = r[4],
        file = r[5] or nil,
        offset = r[6] or nil,
        line = r[7] or nil,
      }
    end
  end
  return data
end

local function finalize(data)
  data.by_import = {}
  data.by_name = {}
  data.nsymbols = 0
  local function add_name(name, pkg)
    local list = data.by_name[name] or {}
    data.by_name[name] = list
    if not vim.tbl_contains(list, pkg) then
      list[#list + 1] = pkg
    end
  end
  for _, pkg in ipairs(data.packages) do
    data.by_import[pkg.import] = pkg
    -- Code refers to a package by the last element of its import path
    -- (`json` for core:encoding/json, declared as `package encoding_json`).
    pkg.alias = pkg.import:match("([^:/]+)$") or pkg.name
    add_name(pkg.alias, pkg)
    add_name(pkg.name, pkg)
    pkg.by_name = {}
    for _, e in ipairs(pkg.entries) do
      pkg.by_name[e.name] = pkg.by_name[e.name] or e
    end
    data.nsymbols = data.nsymbols + #pkg.entries
  end
  return data
end

local function resolve_waiters(data)
  local waiters = state.waiters
  state.waiters = {}
  for _, cb in ipairs(waiters) do
    cb(data)
  end
end

--- Rebuild the index from scratch (asynchronously).
function M.build(cb)
  if cb then
    table.insert(state.waiters, cb)
  end
  if state.building then
    return
  end
  local env, err = environment()
  if not env then
    notify(err, vim.log.levels.ERROR)
    state.waiters = {}
    return
  end
  state.building = true
  local started = vim.uv.hrtime()
  local tasks = discover(env.collections)
  local results = {}
  local next_task, done, running = 1, 0, 0
  local jobs = config.options.jobs or math.min(16, vim.uv.available_parallelism())
  notify(("building index of %d packages…"):format(#tasks))

  local function finish()
    local packages = {}
    for i, task in ipairs(tasks) do
      local pkg = results[i]
      if pkg and pkg.name then
        pkg.import = task.import
        pkg.collection = task.collection
        pkg.dir = task.dir
        packages[#packages + 1] = pkg
      end
    end
    local data = { format = FORMAT, version = env.version, root = env.root, packages = packages }
    vim.schedule(function()
      local dir = config.options.cache_dir
      vim.fn.mkdir(dir, "p")
      for _, old in ipairs(vim.fn.glob(dir .. "/index-*.json", true, true)) do
        os.remove(old)
      end
      write_file(cache_path(env), vim.json.encode(M.pack(data)))
      state.data = finalize(data)
      state.building = false
      notify(("indexed %d packages, %d symbols in %.1fs"):format(
        #packages,
        state.data.nsymbols,
        (vim.uv.hrtime() - started) / 1e9
      ))
      resolve_waiters(state.data)
    end)
  end

  local function pump()
    while running < jobs and next_task <= #tasks do
      local i = next_task
      next_task = next_task + 1
      running = running + 1
      document(tasks[i], env, function(pkg)
        results[i] = pkg
        running = running - 1
        done = done + 1
        if done == #tasks then
          finish()
        else
          pump()
        end
      end)
    end
  end

  if #tasks == 0 then
    finish()
  else
    pump()
  end
end

--- Load the index from cache if possible. Returns nil when a build is needed.
function M.load_cached()
  if state.data then
    return state.data
  end
  local env = environment()
  if not env then
    return nil
  end
  local text = read_file(cache_path(env))
  if not text then
    return nil
  end
  local ok, data = pcall(vim.json.decode, text) -- no nulls are stored (see M.pack)
  if not ok or type(data) ~= "table" or data.format ~= FORMAT then
    return nil
  end
  state.data = finalize(M.unpack(data))
  return state.data
end

--- Call cb(data) once the index is available, building it if needed.
function M.get(cb)
  local data = M.load_cached()
  if data then
    return cb(data)
  end
  M.build(cb)
end

--- The index if it is loaded or cached, without building.
function M.peek()
  return M.load_cached()
end

function M.cache_file()
  local env = environment()
  return env and cache_path(env)
end

function M.clear()
  state.data = nil
end

return M
