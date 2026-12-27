--- @since 26.9.1
-- Centered dialog for external storage: USB drives, Android/PTP/iPhone, SMB, SFTP/FTP, LUKS.

local config_path = (os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/yazi/storage.json"
local gvfs_dir = "/run/user/" .. ya.uid() .. "/gvfs"

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function short_error(msg)
	msg = tostring(msg or ""):gsub("\r", "")
	local line = msg:match("([^\n]+)") or msg
	line = trim(line)
	if #line > 180 then
		line = line:sub(1, 177) .. "..."
	end
	return line
end

local function percent_decode(s)
	return (tostring(s or ""):gsub("%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end

local function url_encode(s)
	return (tostring(s or ""):gsub("[^%w%-%._~]", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local function format_bytes(n)
	n = tonumber(n)
	if not n or n <= 0 then
		return nil
	end
	local units = { "B", "KB", "MB", "GB", "TB", "PB" }
	local i = 1
	while n >= 1024 and i < #units do
		n = n / 1024
		i = i + 1
	end
	if i == 1 then
		return string.format("%d %s", math.floor(n), units[i])
	end
	return string.format("%.1f %s", n, units[i])
end

local function clip(s, max)
	s = trim(s)
	if #s <= max then
		return s
	end
	return s:sub(1, max - 1) .. "…"
end

local function split_uri(uri)
	if type(uri) ~= "string" then
		return nil
	end
	local scheme, rest = uri:match("^(%a[%w+.-]*)://(.*)$")
	if not scheme then
		return nil
	end
	local authority, path = rest:match("^([^/]*)(.*)$")
	local userinfo, hostport = authority:match("^(.*)@(.+)$")
	if not hostport then
		hostport = authority
	end
	return scheme:lower(), userinfo, hostport, path or ""
end

local function parse_userinfo(uri)
	local scheme, userinfo = split_uri(uri)
	if not userinfo or userinfo == "" then
		return "", ""
	end
	userinfo = percent_decode(userinfo)
	if scheme == "smb" then
		local domain, user = userinfo:match("^(.-);(.+)$")
		if domain and user then
			return user, domain
		end
	end
	local user = userinfo:match("^([^:]+)") or userinfo
	return user, ""
end

local function uri_with_user(uri, user, domain)
	local scheme, _, hostport, path = split_uri(uri)
	if not scheme then
		return uri
	end
	user = trim(user)
	if user == "" then
		return scheme .. "://" .. hostport .. path
	end
	local userinfo = url_encode(user)
	if domain and domain ~= "" then
		userinfo = url_encode(domain) .. ";" .. userinfo
	end
	return scheme .. "://" .. userinfo .. "@" .. hostport .. path
end

local function effective_url(url, user, domain)
	user = trim(user)
	if user == "" then
		return url
	end
	return uri_with_user(url, user, domain)
end

local function uri_path(uri)
	local _, _, _, path = split_uri(uri)
	if not path then
		return ""
	end
	return percent_decode(path)
end

local function smb_key(uri)
	if type(uri) ~= "string" then
		return nil
	end
	local authority, rest = uri:match("^smb://([^/]+)/(.*)$")
	if not authority then
		return nil
	end
	authority = authority:gsub("^.*@", "")
	local share = rest:match("^([^/]+)")
	if not authority or not share or share == "" then
		return nil
	end
	return (authority .. "/" .. percent_decode(share)):lower()
end

local function smb_subpath(uri)
	local _, rest = (tostring(uri or "")):match("^smb://([^/]+)/(.*)$")
	if not rest then
		return ""
	end
	local sub = rest:match("^[^/]*/(.*)$")
	if not sub or sub == "" then
		return ""
	end
	return "/" .. percent_decode(sub)
end

local function remote_entry_id(uri)
	local scheme, userinfo, hostport, path = split_uri(uri)
	if not scheme then
		return trim(uri):lower()
	end
	path = (path or ""):gsub("/+$", "")
	local auth = hostport:lower()
	if userinfo and userinfo ~= "" then
		auth = userinfo:lower() .. "@" .. auth
	end
	return scheme .. "://" .. auth .. path
end

local function remote_mount_key(uri)
	local scheme, userinfo, hostport = split_uri(uri)
	if not scheme or not hostport or hostport == "" then
		return nil
	end
	local user = ""
	if userinfo and userinfo ~= "" then
		user = (userinfo:match("^([^:]+)") or userinfo):lower() .. "@"
	end
	return scheme .. "://" .. user .. hostport:lower()
end

local function normalize_gio_uri(uri)
	uri = trim(uri):gsub("/+$", "")
	local scheme, rest = uri:match("^(%a[%w+.-]*)://(.*)$")
	if scheme then
		return scheme:lower() .. "://" .. rest:lower()
	end
	return uri:lower()
end

local function file_uri_to_path(uri)
	local path = uri and uri:match("^file://(.*)$")
	if not path then
		return nil
	end
	return percent_decode(path)
end

local function join_mount_path(mp, sub)
	if not mp or not sub or sub == "" or sub == "/" then
		return mp
	end
	return mp:gsub("/+$", "") .. "/" .. sub:gsub("^/+", "")
end

local function load_config()
	local file = io.open(config_path, "r")
	if not file then
		return { smb = {}, remote = {} }
	end
	local data = file:read("*all")
	file:close()
	local ok, cfg = pcall(ya.json_decode, data)
	if not ok or type(cfg) ~= "table" then
		return { smb = {}, remote = {} }
	end
	if type(cfg.smb) ~= "table" then
		cfg.smb = {}
	end
	if type(cfg.remote) ~= "table" then
		cfg.remote = {}
	end
	return cfg
end

local function save_config(cfg)
	return fs.write(Url(config_path), ya.json_encode(cfg))
end

local function run_cmd(prog, args)
	local out, err = Command(prog):arg(args):output()
	if not out then
		return false, "", tostring(err)
	end
	local stdout = out.stdout or ""
	local stderr = out.stderr or ""
	if out.status and out.status.success then
		return true, stdout, ""
	end
	local msg = trim(stderr) ~= "" and short_error(stderr) or short_error(stdout)
	return false, stdout, msg
end

local function run_cmd_timeout(secs, prog, args)
	local full = { tostring(secs), prog }
	for _, a in ipairs(args or {}) do
		full[#full + 1] = a
	end
	local ok, stdout, msg = run_cmd("timeout", full)
	if not ok and (not msg or msg == "") then
		msg = "Command timed out or failed"
	end
	return ok, stdout, msg
end

local function output_error(out)
	local lines = {}
	for _, s in ipairs({ (out and out.stderr) or "", (out and out.stdout) or "" }) do
		for line in s:gmatch("[^\r\n]+") do
			local l = trim(line)
			if l ~= "" then
				lines[#lines + 1] = l
			end
		end
	end
	local keywords = {
		"failed",
		"error",
		"denied",
		"refused",
		"cancelled",
		"canceled",
		"not found",
		"timed out",
		"unreachable",
		"no route",
		"not mounted",
		"incorrect",
		"invalid",
		"logon failure",
		"no such",
		"busy",
		"not authorized",
		"notauthorized",
	}
	for _, l in ipairs(lines) do
		local lower = l:lower()
		for _, kw in ipairs(keywords) do
			if lower:find(kw, 1, true) then
				return short_error(l)
			end
		end
	end
	for _, l in ipairs(lines) do
		if not l:match("^Authentication Required") and not l:match(":$") and not l:match("^Domain %[") then
			return short_error(l)
		end
	end
	local joined = table.concat(lines, " "):lower()
	if joined:find("password", 1, true) or joined:find("authentication", 1, true) then
		return "Authentication required"
	end
	if #lines > 0 then
		return short_error(lines[#lines])
	end
	return "Unknown error"
end

local function is_transport_error(msg)
	msg = tostring(msg or ""):lower()
	local pats = {
		"connection refused",
		"no route to host",
		"network is unreachable",
		"could not connect",
		"timed out",
		"host is down",
		"name or service not known",
		"no such host",
		"temporary failure in name resolution",
		"connection reset",
		"connection timed out",
		"connection to",
		"failed to connect",
		"input/output error",
	}
	for _, p in ipairs(pats) do
		if msg:find(p, 1, true) then
			return true
		end
	end
	return false
end

local function temp_file(content)
	local out = Command("mktemp"):arg({ "/tmp/yazi-storage-XXXXXX" }):output()
	local path = out and out.status and out.status.success and trim(out.stdout or "") or ""
	if path == "" then
		return nil
	end
	local f = io.open(path, "wb")
	if not f then
		os.remove(path)
		return nil
	end
	f:write(content)
	f:close()
	return path
end

local function with_temp_file(content, fn)
	local path = temp_file(content)
	if not path then
		return false, "Could not create temporary file"
	end
	local ok, a, b = fn(path)
	os.remove(path)
	return ok, a, b
end

local function pick_mountpoint(mps)
	local first
	for _, m in ipairs(mps or {}) do
		if m and m ~= "" and m:sub(1, 1) ~= "[" then
			if m == "/" then
				return m
			end
			if not first then
				first = m
			end
		end
	end
	return first
end

local function parse_lsblk(stdout)
	local ok, data = pcall(ya.json_decode, stdout or "")
	if not ok or type(data) ~= "table" then
		return {}, {}, {}
	end
	local external_items, internal_items, luks_items = {}, {}, {}
	local function walk(nodes, parent_ext, parent_model, under_luks)
		for _, n in ipairs(nodes or {}) do
			local ext = parent_ext or n.rm == true or n.tran == "usb" or n.tran == "mmc"
			local model = n.model or parent_model
			local kname = n.kname or n.name or ""
			local dev = kname:match("^/dev/") and kname or ("/dev/" .. kname)
			local ignored = n.type == "loop"
				or n.type == "rom"
				or n.type == "ram"
				or n.type == "zram"
				or kname:match("^loop%d")
				or kname:match("^ram%d")
				or kname:match("^zram%d")
				or kname:match("^sr%d")
			local fstype = n.fstype
			local is_disk_or_part = n.type == "part" or n.type == "disk"

			if under_luks then
				-- handled by the LUKS parent
			elseif is_disk_or_part and fstype == "crypto_LUKS" and not ignored then
				local unlocked_dev, child_fstype, child_path
				for _, c in ipairs(n.children or {}) do
					local cdev = c.kname or c.name
					if cdev and (c.type == "crypt" or (c.fstype and c.fstype ~= "" and c.fstype ~= "crypto_LUKS")) then
						unlocked_dev = cdev:match("^/dev/") and cdev or ("/dev/" .. cdev)
						child_fstype = c.fstype
						child_path = pick_mountpoint(c.mountpoints)
						break
					end
				end
				local name = n.label
				if not name or name == "" then
					name = model and (model .. " / " .. kname) or kname
				end
				luks_items[#luks_items + 1] = {
					key = "luks:" .. dev,
					kind = "luks",
					name = name,
					type_label = "LUKS",
					device = dev,
					size = tonumber(n.size),
					model = model,
					internal = not ext,
					locked = unlocked_dev == nil,
					unlocked = unlocked_dev ~= nil,
					unlocked_device = unlocked_dev,
					child_fstype = child_fstype,
					path = child_path,
					mounted = child_path ~= nil,
				}
			elseif is_disk_or_part and fstype and fstype ~= "" and fstype ~= "swap" and fstype ~= "crypto_LUKS" and not ignored then
				local mp = pick_mountpoint(n.mountpoints)
				local label = n.label
				if not label or label == "" then
					label = model and (model .. " / " .. kname) or kname
				end
				local type_label = ext and (n.tran == "mmc" and "SD" or "USB") or "Disk"
				local item = {
					key = "disk:" .. dev,
					kind = "disk",
					name = label,
					type_label = type_label,
					device = dev,
					fstype = fstype,
					size = tonumber(n.size),
					model = model,
					internal = not ext,
					path = mp,
					mounted = mp ~= nil,
				}
				if ext then
					external_items[#external_items + 1] = item
				else
					internal_items[#internal_items + 1] = item
				end
			end

			if fstype ~= "crypto_LUKS" and n.children then
				walk(n.children, ext, model, under_luks)
			end
		end
	end
	walk(data.blockdevices, false, nil, false)
	local function by_name(a, b)
		return (a.name or ""):lower() < (b.name or ""):lower()
	end
	table.sort(external_items, by_name)
	table.sort(internal_items, by_name)
	table.sort(luks_items, by_name)
	return external_items, internal_items, luks_items
end

local function parse_gio_mounts(stdout)
	local volumes = {}
	local cur_drive, cur_vol
	for line in (stdout or ""):gmatch("[^\r\n]+") do
		local _, kind, _, text = line:match("^(%s*)(%a+)%((%d+)%):%s*(.*)$")
		if kind == "Drive" then
			cur_drive = { name = text, removable = false }
			cur_vol = nil
		elseif kind == "Volume" then
			cur_vol = { name = text, drive = cur_drive, mounts = {}, in_mount = false }
			volumes[#volumes + 1] = cur_vol
		elseif kind == "Mount" then
			if cur_vol then
				cur_vol.in_mount = true
				local uri = text:match("%->%s*(.+)$")
				if uri then
					cur_vol.mounts[#cur_vol.mounts + 1] = trim(uri)
				end
			end
		elseif cur_vol then
			if not cur_vol.in_mount then
				local typ = line:match("^%s*Type:%s*(.-)%s*$")
				local act = line:match("^%s*activation_root=(.-)%s*$")
				if typ then
					cur_vol.type = typ
				elseif act then
					cur_vol.activation_root = trim(act)
				end
			end
		elseif cur_drive then
			local rem = line:match("^%s*is_removable=(%d)")
			if rem then
				cur_drive.removable = rem == "1"
			end
		end
	end
	return volumes
end

local function parse_gvfs_dir_name(name)
	local path = gvfs_dir .. "/" .. name
	if name:match("^smb%-share:") then
		local server = name:match("server=([^,]+)")
		local share = name:match("share=([^,]+)")
		if server and share then
			server, share = percent_decode(server), percent_decode(share)
			local uri = "smb://" .. server .. "/" .. share
			local k = smb_key(uri)
			return {
				key = "smb:" .. (k or normalize_gio_uri(uri)),
				kind = "smb",
				smb_key = k,
				name = share .. " on " .. server,
				type_label = "SMB",
				gio_uri = uri,
				path = path,
				mounted = true,
			}
		end
	elseif name:match("^mtp:") or name:match("^gphoto2:") or name:match("^afc:") then
		local scheme = name:match("^(%a+):")
		local host = name:match("host=([^,]+)") or name:match("uuid=([^,]+)") or ""
		host = percent_decode(host)
		local uri = scheme .. "://" .. host .. "/"
		local label = scheme == "mtp" and "Android device" or (scheme == "gphoto2" and "Camera" or "iPhone")
		local tlabel = scheme == "mtp" and "MTP" or (scheme == "gphoto2" and "PTP" or "AFC")
		return {
			key = "phone:" .. normalize_gio_uri(uri),
			kind = "phone",
			name = label,
			type_label = tlabel,
			gio_uri = uri,
			path = path,
			mounted = true,
		}
	elseif name:match("^sftp:") or name:match("^ftp:") then
		local scheme = name:match("^(%a+):")
		local host = percent_decode(name:match("host=([^,]+)") or "")
		local user = name:match("user=([^,]+)")
		local port = name:match("port=([^,]+)")
		if user then
			user = percent_decode(user)
		end
		local authority = (user and (user .. "@") or "") .. host .. (port and (":" .. port) or "")
		local uri = scheme .. "://" .. authority .. "/"
		local mk = remote_mount_key(uri)
		return {
			key = "remote:" .. (mk or normalize_gio_uri(uri)),
			kind = "remote",
			mount_key = mk,
			name = host .. (user and (" (" .. user .. ")") or ""),
			type_label = scheme == "sftp" and "SFTP" or "FTP",
			gio_uri = uri,
			path = path,
			mounted = true,
		}
	end
	return nil
end

local function scan_gvfs()
	local items = {}
	local out = Command("ls"):arg({ "-1", gvfs_dir }):output()
	if not out or not out.status or not out.status.success then
		return items
	end
	for name in (out.stdout or ""):gmatch("[^\r\n]+") do
		local item = parse_gvfs_dir_name(trim(name))
		if item then
			items[#items + 1] = item
		end
	end
	return items
end

local function gvfs_matches_item(g, item)
	if not g or not item or g.kind ~= item.kind then
		return false
	end
	if item.key and g.key == item.key then
		return true
	end
	if item.kind == "smb" and item.smb_key and g.smb_key == item.smb_key then
		return true
	end
	if item.kind == "remote" and item.mount_key and g.mount_key == item.mount_key then
		return true
	end
	if item.kind == "phone" then
		local a = item.gio_uri and normalize_gio_uri(item.gio_uri) or ""
		local b = g.gio_uri and normalize_gio_uri(g.gio_uri) or ""
		return a ~= "" and a == b
	end
	return false
end

local function classify_volume(v, mp)
	local typ = (v.type or ""):lower()
	local act = trim(v.activation_root or "")
	local act_lower = act:lower()
	local base = (mp or ""):match("([^/]+)$") or ""
	local path = base:lower()
	local scheme
	if act_lower:match("^mtp:") or typ:find("mtp", 1, true) or path:match("^mtp:") then
		scheme = "mtp"
	elseif act_lower:match("^gphoto2?:") or typ:find("gphoto", 1, true) or path:match("^gphoto2?:") then
		scheme = "gphoto2"
	elseif act_lower:match("^afc:") or typ:find("afc", 1, true) or path:match("^afc:") then
		scheme = "afc"
	elseif act_lower:match("^smb://") or typ:find("smb", 1, true) or path:match("^smb%-share:") then
		scheme = "smb"
	elseif act_lower:match("^sftp://") or typ:find("sftp", 1, true) or path:match("^sftp:") then
		scheme = "sftp"
	elseif act_lower:match("^ftp://") or typ:find("ftp", 1, true) or path:match("^ftp:") then
		scheme = "ftp"
	end
	return scheme, act
end

local function collect(show_internal)
	local external, internal, luks = {}, {}, {}
	local lsout = Command("lsblk"):arg({ "-J", "-b", "-o", "NAME,KNAME,LABEL,FSTYPE,SIZE,RM,TRAN,MOUNTPOINTS,MODEL,TYPE" }):output()
	if lsout and lsout.status and lsout.status.success then
		external, internal, luks = parse_lsblk(lsout.stdout)
	end

	local phones, smbs, remotes = {}, {}, {}
	local gout = Command("gio"):arg({ "mount", "-li" }):output()
	if gout and gout.status and gout.status.success then
		for _, v in ipairs(parse_gio_mounts(gout.stdout)) do
			local mp = nil
			local mount_uri = nil
			for _, uri in ipairs(v.mounts or {}) do
				mount_uri = mount_uri or uri
				local p = file_uri_to_path(uri)
				if p then
					mp = p
					break
				end
			end
			local scheme, act = classify_volume(v, mp)
			if scheme then
				if scheme == "mtp" or scheme == "gphoto2" or scheme == "afc" then
					local uri = ""
					for _, muri in ipairs(v.mounts or {}) do
						if muri:match("^" .. scheme .. "://") then
							uri = muri
							break
						end
					end
					if uri == "" then
						uri = (act ~= "" and act:match("^" .. scheme .. "://")) and act or (mount_uri or (scheme .. "://"))
					end
					local tlabel = scheme == "mtp" and "MTP" or (scheme == "gphoto2" and "PTP" or "AFC")
					local label = scheme == "mtp" and "Android device" or (scheme == "gphoto2" and "Camera" or "iPhone")
					phones[#phones + 1] = {
						key = "phone:" .. normalize_gio_uri(uri),
						kind = "phone",
						name = (v.name ~= "" and v.name) or label,
						type_label = tlabel,
						gio_uri = uri,
						path = mp,
						mounted = mp ~= nil,
					}
				elseif scheme == "smb" then
					local uri = act:match("^smb://") and act or ""
					if uri == "" and mp then
						local base = mp:match("([^/]+)$") or ""
						local server = base:match("server=([^,]+)")
						local share = base:match("share=([^,]+)")
						if server and share then
							uri = "smb://" .. percent_decode(server) .. "/" .. percent_decode(share)
						end
					end
					local k = smb_key(uri)
					if not k and mp then
						local base = mp:match("([^/]+)$") or ""
						local server = base:match("server=([^,]+)")
						local share = base:match("share=([^,]+)")
						if server and share then
							k = (percent_decode(server) .. "/" .. percent_decode(share)):lower()
						end
					end
					if k or mp then
						smbs[#smbs + 1] = {
							key = "smb:" .. (k or normalize_gio_uri(uri) or mp),
							kind = "smb",
							smb_key = k,
							name = (v.name ~= "" and v.name) or (k or "SMB share"),
							type_label = "SMB",
							gio_uri = (uri ~= "" and uri) or ("smb://" .. (k or mp)),
							path = mp,
							mounted = mp ~= nil,
						}
					end
				else
					local uri = act:match("^" .. scheme .. "://") and act or ""
					if uri == "" and mp then
						local base = mp:match("([^/]+)$") or ""
						local host = base:match("host=([^,]+)")
						local user = base:match("user=([^,]+)")
						local port = base:match("port=([^,]+)")
						if host then
							local authority = (user and (percent_decode(user) .. "@") or "")
								.. percent_decode(host)
								.. (port and (":" .. port) or "")
							uri = scheme .. "://" .. authority .. "/"
						end
					end
					local mk = remote_mount_key(uri)
					if mk then
						remotes[#remotes + 1] = {
							key = "remote:" .. mk,
							kind = "remote",
							mount_key = mk,
							name = (v.name ~= "" and v.name) or (uri:match("^%a+://([^/]+)") or "Remote"),
							type_label = scheme == "sftp" and "SFTP" or "FTP",
							gio_uri = uri,
							path = mp,
							mounted = mp ~= nil,
						}
					end
				end
			end
		end
	end

	-- Enrich volume-monitor entries with gvfs mount paths (mount URIs like mtp:// aren't file://).
	local gvfs_items = scan_gvfs()
	for _, list in ipairs({ phones, smbs, remotes }) do
		for _, it in ipairs(list) do
			for _, g in ipairs(gvfs_items) do
				if gvfs_matches_item(g, it) then
					if not it.path or it.path == "" then
						it.path = g.path
					end
					it.mounted = true
					break
				end
			end
		end
	end

	-- Fallback: pick up gvfs mounts that aren't represented by a volume monitor.
	local seen_path, seen_key = {}, {}
	for _, list in ipairs({ phones, smbs, remotes }) do
		for _, it in ipairs(list) do
			if it.path then
				seen_path[it.path] = true
			end
			seen_key[it.key] = true
		end
	end
	for _, it in ipairs(gvfs_items) do
		if not (it.path and seen_path[it.path]) and not seen_key[it.key] then
			seen_path[it.path] = true
			seen_key[it.key] = true
			if it.kind == "phone" then
				phones[#phones + 1] = it
			elseif it.kind == "smb" then
				smbs[#smbs + 1] = it
			elseif it.kind == "remote" then
				remotes[#remotes + 1] = it
			end
		end
	end

	local function sort_items(list)
		table.sort(list, function(a, b)
			return (a.name or ""):lower() < (b.name or ""):lower()
		end)
	end
	sort_items(phones)
	sort_items(smbs)
	sort_items(remotes)

	local cfg = load_config()

	-- Merge saved SMB entries with gvfs mounts.
	local used_smb = {}
	local smb_items = {}
	for _, entry in ipairs(cfg.smb) do
		if type(entry) == "table" and type(entry.url) == "string" and trim(entry.url) ~= "" then
			local url = trim(entry.url)
			local k = smb_key(url)
			local merged
			for j, g in ipairs(smbs) do
				if k and g.smb_key == k then
					merged = g
					used_smb[j] = true
					break
				end
			end
			local sub = smb_subpath(url)
			local mp = merged and merged.path or nil
			local name = trim(entry.name)
			if name == "" then
				name = merged and merged.name or (k or url)
			end
			smb_items[#smb_items + 1] = {
				key = "smbcfg:" .. remote_entry_id(url),
				kind = "smb",
				smb_key = k,
				name = name,
				type_label = "SMB",
				config_url = url,
				user = trim(entry.user),
				domain = trim(entry.domain),
				saved = true,
				gio_uri = merged and merged.gio_uri or url,
				path = merged and join_mount_path(mp, sub) or nil,
				mounted = merged and merged.mounted or false,
			}
		end
	end
	for j, g in ipairs(smbs) do
		if not used_smb[j] then
			g.name = g.name or g.smb_key or "SMB share"
			smb_items[#smb_items + 1] = g
		end
	end
	sort_items(smb_items)

	-- Merge saved SFTP/FTP remotes with gvfs mounts (by scheme+host, path is appended).
	local used_remote = {}
	local remote_items = {}
	for _, entry in ipairs(cfg.remote) do
		if type(entry) == "table" and type(entry.url) == "string" and trim(entry.url) ~= "" then
			local url = trim(entry.url)
			local eff = effective_url(url, trim(entry.user), nil)
			local mk = remote_mount_key(eff)
			local scheme = (split_uri(url)) or "sftp"
			local merged
			for j, g in ipairs(remotes) do
				if mk and g.mount_key == mk then
					merged = g
					used_remote[j] = true
					break
				end
			end
			local sub = uri_path(url)
			local name = trim(entry.name)
			if name == "" then
				name = merged and merged.name or (url:match("^%a+://([^/]+)") or url)
			end
			remote_items[#remote_items + 1] = {
				key = "remotecfg:" .. remote_entry_id(url),
				kind = "remote",
				mount_key = mk,
				name = name,
				type_label = scheme == "ftp" and "FTP" or "SFTP",
				config_url = url,
				user = trim(entry.user),
				saved = true,
				gio_uri = merged and merged.gio_uri or eff,
				path = merged and join_mount_path(merged.path, sub) or nil,
				mounted = merged and merged.mounted or false,
			}
		end
	end
	for j, g in ipairs(remotes) do
		if not used_remote[j] then
			remote_items[#remote_items + 1] = g
		end
	end
	sort_items(remote_items)

	local items = {}
	local function append(list)
		for _, it in ipairs(list) do
			items[#items + 1] = it
		end
	end
	append(external)
	if show_internal then
		append(internal)
	end
	append(phones)
	append(smb_items)
	append(remote_items)
	for _, it in ipairs(luks) do
		if show_internal or not it.internal then
			items[#items + 1] = it
		end
	end
	return items
end

local function find_updated(items, old)
	if not old then
		return nil
	end
	for _, it in ipairs(items) do
		if old.key and it.key == old.key then
			return it
		end
	end
	if old.kind == "smb" and old.smb_key then
		for _, it in ipairs(items) do
			if it.kind == "smb" and it.mounted and it.smb_key == old.smb_key then
				return it
			end
		end
	end
	if old.kind == "remote" then
		local mk = old.mount_key
			or (old.config_url and remote_mount_key(effective_url(old.config_url, old.user, nil)))
		if mk then
			for _, it in ipairs(items) do
				if it.kind == "remote" and it.mounted and it.mount_key == mk then
					return it
				end
			end
		end
	end
	return nil
end

local function item_signature(items)
	local parts = {}
	for _, it in ipairs(items or {}) do
		parts[#parts + 1] = table.concat({
			tostring(it.key or ""),
			tostring(it.name or ""),
			tostring(it.type_label or ""),
			tostring(it.path or ""),
			tostring(it.mounted and 1 or 0),
			tostring(it.locked and 1 or 0),
			tostring(it.unlocked and 1 or 0),
			tostring(it.unlocked_device or ""),
			tostring(it.fstype or ""),
			tostring(it.size or ""),
			tostring(it.user or ""),
			tostring(it.domain or ""),
		}, "\31")
	end
	return table.concat(parts, "\30")
end

local function item_detail_base(item)
	if not item then
		return ""
	end
	local parts = {}
	local t = item.type_label or item.kind or ""
	if item.kind == "luks" then
		if item.locked then
			parts[#parts + 1] = "LUKS locked"
		else
			parts[#parts + 1] = "LUKS unlocked"
			if item.child_fstype and item.child_fstype ~= "" then
				parts[#parts + 1] = item.child_fstype
			end
			if item.unlocked_device then
				parts[#parts + 1] = "as " .. item.unlocked_device
			end
		end
	else
		local head = t
		if item.fstype and item.fstype ~= "" and item.fstype ~= t then
			head = head .. " " .. item.fstype
		end
		parts[#parts + 1] = head
	end
	if item.size then
		parts[#parts + 1] = format_bytes(item.size)
	end
	if item.model and item.model ~= "" then
		parts[#parts + 1] = clip(item.model, 18)
	end
	if item.device then
		parts[#parts + 1] = item.device
	end
	if item.mounted then
		if item.path then
			parts[#parts + 1] = item.path
		end
	elseif item.kind == "luks" then
		if not item.locked then
			parts[#parts + 1] = "not mounted"
		end
	elseif item.gio_uri or item.config_url then
		parts[#parts + 1] = item.config_url or item.gio_uri
	end
	return table.concat(parts, " | ")
end

local function df_detail(item)
	if not item or not item.path or not item.mounted then
		return ""
	end
	local out = Command("timeout"):arg({ "2", "df", "-B1", "--output=size,avail", item.path }):output()
	if not out or not out.status or not out.status.success then
		return ""
	end
	local last
	for line in (out.stdout or ""):gmatch("[^\r\n]+") do
		if trim(line) ~= "" then
			last = trim(line)
		end
	end
	if not last then
		return ""
	end
	local size, avail = last:match("^(%d+)%s+(%d+)")
	size, avail = tonumber(size), tonumber(avail)
	if not size or not avail then
		return ""
	end
	local a, b = format_bytes(avail) or "0 B", format_bytes(size) or "0 B"
	local an, au = a:match("^([%d%.]+)%s*(%a+)$")
	local bn, bu = b:match("^([%d%.]+)%s*(%a+)$")
	if an and bn and au == bu then
		return "free " .. an .. "/" .. bn .. " " .. bu
	end
	return "free " .. a .. " of " .. b
end

local toggle_ui = ya.sync(function(self)
	if self.children then
		Modal:children_remove(self.children)
		self.children = nil
	else
		self.children = Modal:children_add(self, 10)
	end
	ui.render()
end)

local init_state = ya.sync(function(self)
	self.items = self.items or {}
	self.cursor = self.cursor or 0
	if self.show_internal == nil then
		self.show_internal = false
	end
	self.filter = ""
	self.status = ""
	self.status_level = "info"
	self.status_ts = 0
	self.detail = ""
	self.detail_version = 0
	self.detail_with_df = true
	self.sig = ""
	if not self.children then
		self.children = Modal:children_add(self, 10)
	end
	ui.render()
end)

local function filter_items(items, filter)
	if not filter or filter == "" then
		return items or {}
	end
	local terms = {}
	for w in filter:lower():gmatch("%S+") do
		terms[#terms + 1] = w
	end
	if #terms == 0 then
		return items or {}
	end
	local out = {}
	for _, it in ipairs(items or {}) do
		local hay = table.concat({
			tostring(it.name or ""),
			tostring(it.type_label or ""),
			tostring(it.path or ""),
			tostring(it.device or ""),
			tostring(it.gio_uri or ""),
			tostring(it.config_url or ""),
			tostring(it.kind or ""),
			tostring(it.fstype or ""),
		}, " "):lower()
		local ok = true
		for _, term in ipairs(terms) do
			if not hay:find(term, 1, true) then
				ok = false
				break
			end
		end
		if ok then
			out[#out + 1] = it
		end
	end
	return out
end

local update_items = ya.sync(function(self, items, key)
	items = items or {}
	local sig = item_signature(items)
	if self.sig == sig then
		return false
	end
	self.sig = sig
	self.items = items
	local vis = filter_items(self.items, self.filter)
	if #vis == 0 then
		self.cursor = 0
	else
		local found
		if key then
			for i, it in ipairs(vis) do
				if it.key == key then
					found = i - 1
					break
				end
			end
		end
		if found then
			self.cursor = found
		else
			self.cursor = math.max(0, math.min(self.cursor or 0, #vis - 1))
		end
	end
	ui.render()
	return true
end)

local update_cursor = ya.sync(function(self, delta)
	local vis = filter_items(self.items, self.filter)
	if #vis == 0 then
		self.cursor = 0
	else
		self.cursor = math.max(0, math.min((self.cursor or 0) + delta, #vis - 1))
	end
	self.status = ""
	self.status_level = "info"
	ui.render()
	local it = vis[self.cursor + 1]
	return it and item_detail_base(it) or ""
end)

local active_item = ya.sync(function(self)
	local vis = filter_items(self.items, self.filter)
	return vis[(self.cursor or 0) + 1]
end)

local get_show_internal = ya.sync(function(self)
	return self.show_internal == true
end)

local set_show_internal = ya.sync(function(self, value)
	self.show_internal = value == true
end)

local set_filter = ya.sync(function(self, filter)
	self.filter = filter or ""
	self.cursor = 0
	self.status = ""
	self.status_level = "info"
	ui.render()
end)

local get_filter = ya.sync(function(self)
	return self.filter or ""
end)

local set_status = ya.sync(function(self, msg, level)
	if self.status == (msg or "") and self.status_level == (level or "info") then
		return
	end
	self.status = msg or ""
	self.status_level = level or "info"
	self.status_ts = ya.time() or 0
	ui.render()
end)

local expire_status = ya.sync(function(self, ttl)
	if not self.status or self.status == "" then
		return false
	end
	if (ya.time() or 0) - (self.status_ts or 0) < ttl then
		return false
	end
	self.status = ""
	self.status_level = "info"
	ui.render()
	return true
end)

local set_detail = ya.sync(function(self, text)
	text = text or ""
	if self.detail == text then
		return
	end
	self.detail = text
	ui.render()
end)

local request_detail = ya.sync(function(self, with_df)
	self.detail_version = (self.detail_version or 0) + 1
	self.detail_with_df = with_df ~= false
end)

local detail_request = ya.sync(function(self)
	return self.detail_version or 0, self.detail_with_df ~= false
end)

local M = {
	keys = {
		{ on = "q", run = "quit" },
		{ on = "<Esc>", run = "quit" },
		{ on = "k", run = "up" },
		{ on = "j", run = "down" },
		{ on = "<Up>", run = "up" },
		{ on = "<Down>", run = "down" },
		{ on = "<Enter>", run = "go" },
		{ on = "l", run = "go" },
		{ on = "<Right>", run = "go" },
		{ on = "m", run = "mount" },
		{ on = "u", run = "unmount" },
		{ on = "e", run = "eject" },
		{ on = "r", run = "refresh" },
		{ on = "a", run = "add" },
		{ on = "n", run = "browse" },
		{ on = "d", run = "forget" },
		{ on = "/", run = "filter" },
		{ on = "i", run = "internal" },
		{ on = "t", run = "tab" },
		{ on = "<C-Enter>", run = "tab" },
		{ on = "c", run = "copy" },
		{ on = "L", run = "lock" },
	},
}

function M:new(area)
	self:layout(area)
	return self
end

function M:layout(area)
	local w = math.min(area.w, math.max(60, math.min(math.floor(area.w * 0.80), 108)))
	local h = math.min(area.h, math.max(12, math.min(math.floor(area.h * 0.72), 30)))
	local x = area.x + math.floor((area.w - w) / 2)
	local y = area.y + math.floor((area.h - h) / 2)
	self._area = ui.Rect { x = x, y = y, w = w, h = h }
end

local function fail(msg)
	msg = tostring(msg or "Unknown error")
	set_status(msg, "error")
	ya.notify { title = "Storage", content = msg, level = "error", timeout = 6 }
end

local function picker_keys()
	local keys = {}
	for i = 1, 9 do
		keys[#keys + 1] = tostring(i)
	end
	for c = string.byte("a"), string.byte("z") do
		keys[#keys + 1] = string.char(c)
	end
	return keys
end

local function udisks(action, device, extra_args)
	local args = { action, "-b", device }
	if extra_args then
		for _, a in ipairs(extra_args) do
			args[#args + 1] = a
		end
	end
	args[#args + 1] = "--no-user-interaction"
	local ok, stdout, msg = run_cmd("udisksctl", args)
	if not ok and msg and (msg:lower():find("notauthorized", 1, true) or msg:lower():find("not authorized", 1, true)) then
		local args2 = { action, "-b", device }
		if extra_args then
			for _, a in ipairs(extra_args) do
				args2[#args2 + 1] = a
			end
		end
		ok, stdout, msg = run_cmd("udisksctl", args2)
		if not ok and msg and (msg:lower():find("notauthorized", 1, true) or msg:lower():find("not authorized", 1, true)) then
			local args3 = { "-n", "udisksctl", action, "-b", device }
			if extra_args then
				for _, a in ipairs(extra_args) do
					args3[#args3 + 1] = a
				end
			end
			args3[#args3 + 1] = "--no-user-interaction"
			ok, stdout, msg = run_cmd("sudo", args3)
		end
	end
	return ok, stdout, msg
end

local function gio_try(uri, extra_args, stdin_text)
	local args = { "mount" }
	if extra_args then
		for _, a in ipairs(extra_args) do
			args[#args + 1] = a
		end
	end
	args[#args + 1] = uri
	if not stdin_text then
		local out, err = Command("gio"):arg(args):output()
		if not out then
			return false, tostring(err)
		end
		if out.status and out.status.success then
			return true
		end
		return false, output_error(out)
	end
	local child, cerr = Command("gio"):arg(args):stdin(Command.PIPED):stdout(Command.PIPED):stderr(Command.PIPED):spawn()
	if not child then
		return false, tostring(cerr)
	end
	child:write_all(stdin_text)
	child:flush()
	local out, err = child:wait_with_output()
	if not out then
		return false, tostring(err)
	end
	if out.status and out.status.success then
		return true
	end
	return false, output_error(out)
end

local function update_saved_creds(item, user, domain)
	if not item.saved or not item.config_url then
		return
	end
	local cfg = load_config()
	local list_name = item.kind == "smb" and "smb" or "remote"
	for _, e in ipairs(cfg[list_name]) do
		if type(e) == "table" and e.url == item.config_url then
			if trim(e.user) ~= trim(user) or (item.kind == "smb" and trim(e.domain) ~= trim(domain)) then
				e.user = trim(user)
				if item.kind == "smb" then
					e.domain = trim(domain)
				end
				save_config(cfg)
			end
			return
		end
	end
end

local function mount_network_url(scheme, url, opts)
	opts = opts or {}
	if scheme ~= "smb" and scheme ~= "sftp" and scheme ~= "ftp" then
		return false, "Unsupported network share", { user = "", domain = "" }
	end
	local parsed_user, parsed_domain = parse_userinfo(url)
	local user = trim(opts.user or "")
	if user == "" then
		user = parsed_user
	end
	local domain = trim(opts.domain or "")
	if domain == "" then
		domain = parsed_domain
	end
	if scheme == "sftp" and user == "" and opts.password == nil then
		user = ya.user_name() or ""
	end
	local info = { user = user, domain = scheme == "smb" and domain or "" }
	local function ok_result()
		return true, nil, info
	end
	local function err_result(err)
		return false, err, info
	end

	local ok, err
	if opts.password == nil then
		if user == "" then
			ok, err = gio_try(url, { "--anonymous" })
		else
			ok, err = gio_try(effective_url(url, user, domain))
		end
		if ok then
			return ok_result()
		end
		if is_transport_error(err or "") then
			return err_result(err)
		end
	end

	if opts.password ~= nil then
		local authed_uri, stdin
		if scheme == "smb" then
			if domain ~= "" then
				authed_uri = uri_with_user(url, user, domain)
				stdin = (opts.password or "") .. "\n"
			else
				authed_uri = uri_with_user(url, user, nil)
				stdin = "\n" .. (opts.password or "") .. "\n"
			end
		else
			authed_uri = uri_with_user(url, user, nil)
			stdin = (opts.password or "") .. "\n"
		end
		ok, err = gio_try(authed_uri, nil, stdin)
		if ok then
			return ok_result()
		end
		return err_result(err)
	end

	if scheme == "smb" then
		if user == "" then
			local u, ev = ya.input {
				title = "SMB username (blank = cancel):",
				pos = { "top-center", y = 3, w = 56 },
				value = "",
			}
			if ev ~= 1 then
				return false, nil, info
			end
			user = trim(u)
			if user == "" then
				return false, nil, info
			end
			info.user = user
		end
		local pass, evp = ya.input {
			title = "SMB password for " .. user .. ":",
			pos = { "top-center", y = 3, w = 56 },
			obscure = true,
		}
		if evp ~= 1 then
			return false, nil, info
		end
		local authed_uri, stdin
		if domain ~= "" then
			authed_uri = uri_with_user(url, user, domain)
			stdin = (pass or "") .. "\n"
		else
			authed_uri = uri_with_user(url, user, nil)
			stdin = "\n" .. (pass or "") .. "\n"
		end
		ok, err = gio_try(authed_uri, nil, stdin)
		if ok then
			return ok_result()
		end
		return err_result(err)
	end

	if user == "" then
		if scheme == "sftp" then
			local local_user = ya.user_name() or ""
			local u, ev = ya.input {
				title = "SFTP username:",
				pos = { "top-center", y = 3, w = 56 },
				value = local_user,
			}
			if ev ~= 1 then
				return false, nil, info
			end
			user = trim(u)
		else
			local u, ev = ya.input {
				title = "FTP username (blank = cancel):",
				pos = { "top-center", y = 3, w = 56 },
				value = "",
			}
			if ev ~= 1 then
				return false, nil, info
			end
			user = trim(u)
		end
		if user == "" then
			return false, nil, info
		end
		info.user = user
	end
	local pass, evp = ya.input {
		title = (scheme == "sftp" and "SFTP password/passphrase for " or "FTP password for ") .. user .. ":",
		pos = { "top-center", y = 3, w = 56 },
		obscure = true,
	}
	if evp ~= 1 then
		return false, nil, info
	end
	local authed_uri = uri_with_user(url, user, nil)
	ok, err = gio_try(authed_uri, nil, (pass or "") .. "\n")
	if ok then
		return ok_result()
	end
	return err_result(err)
end

local function mount_network(item)
	local url = item.config_url or item.gio_uri
	local scheme = (url:match("^(%a+)://") or ""):lower()
	local ok, err, info = mount_network_url(scheme, url, { user = item.user, domain = item.domain })
	if ok then
		if item.saved and info then
			update_saved_creds(item, info.user or "", info.domain or "")
		end
		return true
	end
	return false, err
end

local function gvfs_snapshot()
	local set = {}
	for _, it in ipairs(scan_gvfs()) do
		if it.path then
			set[it.path] = true
		end
	end
	return set
end

local function find_gio_mount_root(scheme, mount_url, info, attempts)
	attempts = attempts or 6
	info = info or {}
	local eff = effective_url(mount_url, info.user or "", info.domain or "")
	local target = scheme == "smb" and smb_key(eff) or remote_mount_key(eff)
	if not target then
		return nil
	end
	for i = 1, attempts do
		for _, it in ipairs(scan_gvfs()) do
			if scheme == "smb" then
				if it.kind == "smb" and it.smb_key == target then
					return it.path
				end
			elseif it.kind == "remote" and it.mount_key == target then
				return it.path
			end
		end
		local gout = Command("gio"):arg({ "mount", "-li" }):output()
		if gout and gout.status and gout.status.success then
			for _, v in ipairs(parse_gio_mounts(gout.stdout or "")) do
				local mp
				for _, uri in ipairs(v.mounts or {}) do
					local p = file_uri_to_path(uri)
					if p then
						mp = p
						break
					end
				end
				if mp then
					local s, act = classify_volume(v, mp)
					if s == scheme and act ~= "" then
						local matched
						if scheme == "smb" then
							matched = smb_key(act) == target
						else
							matched = remote_mount_key(act) == target
						end
						if matched then
							return mp
						end
					end
				end
			end
		end
		if i < attempts then
			ya.sleep(0.1)
		end
	end
	return nil
end

local function gio_unmount_root(mount_url, info)
	info = info or {}
	local eff = effective_url(mount_url, info.user or "", info.domain or "")
	run_cmd("gio", { "mount", "-u", eff })
end

local function normalize_remote_path(path)
	path = trim(path or "")
	if path == "" then
		return "/"
	end
	local parts = {}
	for seg in path:gmatch("[^/]+") do
		if seg == ".." then
			if #parts > 0 then
				table.remove(parts)
			end
		elseif seg ~= "." and seg ~= "" then
			parts[#parts + 1] = seg
		end
	end
	if #parts == 0 then
		return "/"
	end
	return "/" .. table.concat(parts, "/")
end

local function encode_remote_path(path)
	path = normalize_remote_path(path)
	if path == "/" then
		return ""
	end
	local parts = {}
	for seg in path:gmatch("[^/]+") do
		parts[#parts + 1] = url_encode(seg)
	end
	return "/" .. table.concat(parts, "/")
end

local function join_remote_local(root, subpath)
	subpath = normalize_remote_path(subpath)
	if subpath == "/" then
		return root
	end
	return (root:gsub("/+$", "")) .. subpath
end

local function unlock_luks(item)
	local pass, ev = ya.input {
		title = "LUKS passphrase for " .. (item.device or item.name or "") .. ":",
		pos = { "top-center", y = 3, w = 56 },
		obscure = true,
	}
	if ev ~= 1 then
		return false, nil
	end
	local ok, msg = with_temp_file(pass or "", function(path)
		local ok2, _, msg2 = udisks("unlock", item.device, { "--key-file", path })
		return ok2, msg2
	end)
	if not ok then
		return false, msg
	end
	return true
end

local function mount_item(item)
	if item.kind == "luks" then
		local cur = item
		if cur.locked then
			local ok, msg = unlock_luks(cur)
			if not ok then
				return false, msg
			end
			local items = collect(get_show_internal())
			update_items(items, cur.key)
			cur = find_updated(items, cur)
			if not cur or cur.locked or not cur.unlocked_device then
				return false, "Unlocked, but could not locate the unlocked device"
			end
		end
		if not cur.mounted then
			if not cur.unlocked_device then
				return false, "No unlocked device is available"
			end
			local ok, _, msg = udisks("mount", cur.unlocked_device)
			if not ok then
				return false, msg
			end
			local items = collect(get_show_internal())
			update_items(items, cur.key)
			cur = find_updated(items, cur)
			if not cur then
				return false, "Mounted, but could not locate the mount point"
			end
		end
		return true, cur
	end
	if item.mounted then
		if not item.path or item.path == "" then
			for _, g in ipairs(scan_gvfs()) do
				if gvfs_matches_item(g, item) then
					item.path = g.path
					break
				end
			end
		end
		return true, item
	end
	if item.kind == "disk" then
		local ok, _, msg = udisks("mount", item.device)
		if not ok then
			return false, msg
		end
	elseif item.kind == "phone" then
		local ok, _, msg = run_cmd("gio", { "mount", item.gio_uri })
		if not ok and not tostring(msg or ""):lower():find("already mounted", 1, true) then
			return false, msg
		end
	elseif item.kind == "smb" or item.kind == "remote" then
		local ok, msg = mount_network(item)
		if not ok then
			return false, msg
		end
	else
		return false, "Unsupported storage type"
	end
	local items = collect(get_show_internal())
	update_items(items, item.key)
	local updated = find_updated(items, item)
	if updated and (not updated.path or updated.path == "") then
		for _, g in ipairs(scan_gvfs()) do
			if gvfs_matches_item(g, updated) or gvfs_matches_item(g, item) then
				updated.path = g.path
				updated.mounted = true
				break
			end
		end
	end
	if not updated or not updated.path or updated.path == "" then
		return false, "Mounted, but could not locate the mount point"
	end
	return true, updated
end

local function unmount_item(item)
	if item.kind == "luks" then
		if not item.mounted then
			return true, item
		end
		local ok, _, msg = udisks("unmount", item.unlocked_device or item.device)
		if not ok then
			return false, msg
		end
		local items = collect(get_show_internal())
		update_items(items, item.key)
		return true, find_updated(items, item)
	end
	if not item.mounted then
		return true, item
	end
	if item.kind == "disk" then
		local ok, _, msg = udisks("unmount", item.device)
		if not ok then
			return false, msg
		end
	else
		local target = item.gio_uri or item.config_url or item.path
		local ok, _, msg = run_cmd("gio", { "mount", "-u", target })
		if not ok then
			return false, msg
		end
	end
	local items = collect(get_show_internal())
	update_items(items, item.key)
	return true, find_updated(items, item)
end

local function lock_luks(item)
	if item.kind ~= "luks" then
		return false, "Lock is only available for LUKS devices"
	end
	if item.locked then
		return false, "Already locked"
	end
	if item.mounted then
		local ok, _, msg = udisks("unmount", item.unlocked_device or item.device)
		if not ok then
			return false, msg
		end
	end
	local ok, _, msg = udisks("lock", item.device)
	if not ok then
		return false, msg
	end
	local items = collect(get_show_internal())
	update_items(items, item.key)
	return true, find_updated(items, item)
end

local function eject_item(item)
	if item.kind ~= "disk" then
		return false, "Eject is only available for physical drives"
	end
	if item.internal then
		return false, "Eject is only available for removable drives"
	end
	if item.mounted then
		local ok, _, msg = udisks("unmount", item.device)
		if not ok then
			return false, msg
		end
	end
	local ok, _, msg = udisks("power-off", item.device)
	if not ok then
		return false, msg
	end
	update_items(collect(get_show_internal()))
	return true
end

local function build_detail(item, with_df)
	local text = item_detail_base(item)
	if with_df then
		local free = df_detail(item)
		if free ~= "" then
			text = text ~= "" and (text .. " | " .. free) or free
		end
	end
	return text
end

local function refresh_detail(with_df)
	request_detail(with_df)
end

local function refresh_data(select_key, quiet)
	local items = collect(get_show_internal())
	local changed = update_items(items, select_key)
	refresh_detail(true)
	return changed, items
end

local function add_share()
	local raw_url, ev = ya.input {
		title = "Share URL (smb://host/share, sftp://host/path, ftp://host/path):",
		pos = { "top-center", y = 3, w = 72 },
	}
	if ev ~= 1 or not raw_url or trim(raw_url) == "" then
		set_status("Cancelled")
		return
	end
	local url = trim(raw_url)
	if not url:match("^%a[%w+.-]*://") then
		url = "smb://" .. url
	end
	local scheme = (split_uri(url) or ""):lower()
	if scheme ~= "smb" and scheme ~= "sftp" and scheme ~= "ftp" then
		fail("Unsupported URL scheme (use smb://, sftp://, or ftp://)")
		return
	end
	local _, userinfo = split_uri(url)
	if userinfo and userinfo:find(":", 1, true) then
		fail("Do not include a password in the URL; you'll be prompted when mounting")
		return
	end
	if scheme == "smb" and not smb_key(url) then
		fail("Enter a share URL like smb://host/share")
		return
	end
	if scheme ~= "smb" and not remote_mount_key(url) then
		fail("Enter a URL like sftp://host/path or ftp://host/path")
		return
	end
	local parsed_user, parsed_domain = parse_userinfo(url)
	local cfg = load_config()
	local initial_id = remote_entry_id(url)
	if scheme == "smb" then
		for _, entry in ipairs(cfg.smb) do
			if type(entry) == "table" and entry.url and remote_entry_id(entry.url) == initial_id then
				fail("Share is already in the list")
				return
			end
		end
	else
		for _, entry in ipairs(cfg.remote) do
			if type(entry) == "table" and entry.url and remote_entry_id(entry.url) == initial_id then
				fail("Remote is already in the list")
				return
			end
		end
	end
	local default_user = parsed_user
	if default_user == "" and scheme == "sftp" then
		default_user = ya.user_name() or ""
	end
	local user, ev2 = ya.input {
		title = scheme == "smb" and "Username (optional, blank = guest):" or "Username (optional):",
		pos = { "top-center", y = 3, w = 64 },
		value = default_user,
	}
	if ev2 ~= 1 then
		set_status("Cancelled")
		return
	end
	local domain = ""
	if scheme == "smb" then
		local d, evd = ya.input {
			title = "SMB domain/workgroup (optional):",
			pos = { "top-center", y = 3, w = 64 },
			value = parsed_domain,
		}
		if evd ~= 1 then
			set_status("Cancelled")
			return
		end
		domain = trim(d)
	end
	local name, ev3 = ya.input {
		title = "Display name (optional):",
		pos = { "top-center", y = 3, w = 64 },
	}
	if ev3 ~= 1 then
		set_status("Cancelled")
		return
	end
	local final_user = trim(user)
	url = uri_with_user(url, final_user, scheme == "smb" and domain ~= "" and domain or nil)
	local final_id = remote_entry_id(url)
	if scheme == "smb" then
		for _, entry in ipairs(cfg.smb) do
			if type(entry) == "table" and entry.url and remote_entry_id(entry.url) == final_id then
				fail("Share is already in the list")
				return
			end
		end
	else
		for _, entry in ipairs(cfg.remote) do
			if type(entry) == "table" and entry.url and remote_entry_id(entry.url) == final_id then
				fail("Remote is already in the list")
				return
			end
		end
	end
	local entry = { url = url, user = final_user, name = trim(name) }
	local select_key
	if scheme == "smb" then
		entry.domain = domain
		cfg.smb[#cfg.smb + 1] = entry
		select_key = "smbcfg:" .. final_id
	else
		cfg.remote[#cfg.remote + 1] = entry
		select_key = "remotecfg:" .. final_id
	end
	local ok, err = save_config(cfg)
	if not ok then
		fail("Failed to save config: " .. tostring(err))
		return
	end
	update_items(collect(get_show_internal()), select_key)
	refresh_detail(true)
	set_status("Saved share")
end

local function parse_smbclient_shares(stdout)
	local shares = {}
	local seen = {}
	for line in (stdout or ""):gmatch("[^\r\n]+") do
		if line:sub(1, 1) ~= "\0" then
			local kind, share, comment = line:match("^([^|]+)|([^|]*)|?(.*)$")
			if trim(kind or ""):lower() == "disk" and share and trim(share) ~= "" then
				share = trim(share)
				if not share:match("%$$") and not seen[share:lower()] then
					seen[share:lower()] = true
					shares[#shares + 1] = { name = share, comment = trim(comment or "") }
				end
			end
		end
	end
	return shares
end

local function smb_list_shares(host, port, defaults)
	defaults = defaults or {}
	local port_args = {}
	if port and tostring(port) ~= "445" then
		port_args = { "-p", tostring(port) }
	end
	local function run_list(extra)
		local args = { "-L", "//" .. host }
		for _, a in ipairs(extra) do
			args[#args + 1] = a
		end
		args[#args + 1] = "-g"
		for _, a in ipairs(port_args) do
			args[#args + 1] = a
		end
		return run_cmd_timeout(6, "smbclient", args)
	end
	local ok, stdout, err = run_list({ "-N" })
	if ok then
		local shares = parse_smbclient_shares(stdout)
		if #shares > 0 then
			return shares, nil, nil
		end
	end
	if not ok and is_transport_error(err or "") then
		return nil, nil, err
	end
	local user, ev = ya.input {
		title = "SMB username for " .. host .. " (blank = cancel):",
		pos = { "top-center", y = 3, w = 56 },
		value = defaults.user or "",
	}
	if ev ~= 1 or not user or trim(user) == "" then
		return nil, nil, "cancelled"
	end
	user = trim(user)
	local domain, evd = ya.input {
		title = "SMB domain/workgroup (optional):",
		pos = { "top-center", y = 3, w = 56 },
		value = defaults.domain or "",
	}
	if evd ~= 1 then
		return nil, nil, "cancelled"
	end
	domain = trim(domain)
	local pass, evp = ya.input {
		title = "SMB password for " .. user .. ":",
		pos = { "top-center", y = 3, w = 56 },
		obscure = true,
	}
	if evp ~= 1 then
		return nil, nil, "cancelled"
	end
	local content = "username = " .. user .. "\ndomain = " .. domain .. "\npassword = " .. (pass or "") .. "\n"
	local done, result, lerr = with_temp_file(content, function(path)
		local ok2, out2, msg2 = run_list({ "-A", path })
		if not ok2 then
			return false, nil, msg2
		end
		return true, parse_smbclient_shares(out2), nil
	end)
	if not done then
		return nil, nil, result or lerr or "Failed to list shares"
	end
	if #result == 0 then
		return nil, nil, "No shares found"
	end
	return result, { user = user, domain = domain, password = pass or "" }, nil
end

local function remote_uri_for_subpath(base_url, info, subpath)
	subpath = normalize_remote_path(subpath)
	local scheme = (base_url:match("^(%a+)://") or ""):lower()
	local encoded = encode_remote_path(subpath)
	local uri = (base_url:gsub("/+$", "")) .. encoded
	if scheme ~= "smb" and encoded == "" then
		uri = uri .. "/"
	end
	info = info or {}
	return effective_url(uri, info.user or "", info.domain or "")
end

local function list_remote_dirs(base_url, info, subpath)
	local uri = remote_uri_for_subpath(base_url, info, subpath)
	local out, err = Command("gio"):arg({ "list", "-a", "standard::type", uri }):output()
	if not out then
		return nil, tostring(err)
	end
	if not (out.status and out.status.success) then
		return nil, output_error(out)
	end
	local dirs = {}
	for line in (out.stdout or ""):gmatch("[^\r\n]+") do
		local name, typ = line:match("^(.-)\t%d+\t%((.+)%)$")
		if not name then
			name, typ = line:match("^(.-)\t(.*)$")
		end
		if name and typ and typ:lower():find("directory", 1, true) then
			dirs[#dirs + 1] = name
		end
	end
	table.sort(dirs, function(a, b)
		return a:lower() < b:lower()
	end)
	return dirs
end

local function browse_remote_folders(base_url, info, start_subpath, title)
	local subpath = normalize_remote_path(start_subpath or "/")
	local page = 0
	local page_size = 30
	local keys = picker_keys()
	while true do
		set_status("Browse " .. clip(title, 28) .. ": " .. clip(subpath, 60))
		local dirs, err = list_remote_dirs(base_url, info, subpath)
		if not dirs then
			return nil, err or "Could not list folders"
		end
		local total_pages = math.max(1, math.floor((#dirs + page_size - 1) / page_size))
		if page >= total_pages then
			page = total_pages - 1
		end
		if page < 0 then
			page = 0
		end
		local start = page * page_size + 1
		local stop = math.min(#dirs, start + page_size - 1)
		local cands, actions = {}, {}
		local function add(desc, action)
			local idx = #cands + 1
			if idx > #keys then
				return
			end
			cands[idx] = { on = keys[idx], desc = desc }
			actions[idx] = action
		end
		for i = start, stop do
			add("[DIR] " .. clip(dirs[i], 80), { action = "dir", name = dirs[i] })
		end
		if subpath ~= "/" then
			add("Parent folder", { action = "parent" })
		end
		add("Use this folder", { action = "use" })
		add("Type path manually", { action = "manual" })
		if page > 0 then
			add("Previous page", { action = "prev" })
		end
		if page + 1 < total_pages then
			add("Next page", { action = "next" })
		end
		local idx = ya.which { cands = cands }
		if not idx then
			return nil, nil
		end
		local act = actions[idx]
		if not act then
			return nil, nil
		end
		if act.action == "dir" then
			subpath = normalize_remote_path((subpath == "/" and "" or subpath) .. "/" .. act.name)
			page = 0
		elseif act.action == "parent" then
			local parent = subpath:match("^(.*)/[^/]+$")
			subpath = (parent and parent ~= "" and parent) or "/"
			page = 0
		elseif act.action == "use" then
			return subpath, nil
		elseif act.action == "manual" then
			local value, ev = ya.input {
				title = "Remote folder path (blank = root):",
				pos = { "top-center", y = 3, w = 64 },
				value = subpath == "/" and "" or subpath,
			}
			if ev == 1 then
				subpath = normalize_remote_path(value or "")
				page = 0
			end
		elseif act.action == "prev" then
			page = math.max(0, page - 1)
		elseif act.action == "next" then
			page = page + 1
		end
	end
end

local function local_ipv4_prefixes()
	local prefixes, seen = {}, {}
	local out = Command("ip"):arg({ "-o", "-4", "addr", "show", "scope", "global" }):output()
	if not out or not out.status or not out.status.success then
		return prefixes
	end
	for line in (out.stdout or ""):gmatch("[^\r\n]+") do
		local ip = line:match("inet (%d+%.%d+%.%d+%.%d+)/")
		local prefix = ip and ip:match("^(%d+%.%d+%.%d+)%.")
		if prefix and not seen[prefix] then
			seen[prefix] = true
			prefixes[#prefixes + 1] = prefix
		end
	end
	return prefixes
end

local function scan_lan_ftp()
	local endpoints = {}
	local hosts = { "127.0.0.1" }
	for _, prefix in ipairs(local_ipv4_prefixes()) do
		for i = 1, 254 do
			hosts[#hosts + 1] = prefix .. "." .. i
		end
	end
	local script = [[
import socket, sys
from concurrent.futures import ThreadPoolExecutor
def probe(hp):
    h, p = hp.rsplit(':', 1)
    s = socket.socket()
    s.settimeout(0.25)
    try:
        if s.connect_ex((h, int(p))) == 0:
            print(h + '\t' + p, flush=True)
    finally:
        s.close()
tasks = [h + ':' + str(p) for h in sys.argv[1:] for p in (21, 2121)]
with ThreadPoolExecutor(max_workers=256) as ex:
    list(ex.map(probe, tasks))
]]
	local args = { "-c", script }
	for _, host in ipairs(hosts) do
		args[#args + 1] = host
	end
	local out = Command("python3"):arg(args):output()
	if not out or not out.status or not out.status.success then
		return endpoints
	end
	for line in (out.stdout or ""):gmatch("[^\r\n]+") do
		local host, port = line:match("^([^\t]+)\t(%d+)$")
		if host and port then
			local port_num = tonumber(port)
			local hostport = port_num == 21 and host or (host .. ":" .. port)
			endpoints[#endpoints + 1] = {
				scheme = "ftp",
				host = host,
				port = port_num,
				hostport = hostport,
				default_user = "",
				default_domain = "",
				initial_path = "",
				label = "[FTP] " .. hostport .. " (local network)",
			}
		end
	end
	return endpoints
end

local function discover_services()
	local endpoints = {}
	local seen = {}
	local script = 'for t in _smb._tcp _ftp._tcp _sftp-ssh._tcp; do timeout 3 avahi-browse -pkrt "$t" 2>/dev/null & done; wait'
	local out = Command("sh"):arg({ "-c", script }):output()
	if out and out.stdout then
		for line in out.stdout:gmatch("[^\r\n]+") do
			if line:sub(1, 1) == "=" then
				local fields = {}
				for part in (line .. ";"):gmatch("([^;]*);") do
					fields[#fields + 1] = part
				end
				if (fields[3] or "") == "IPv4" then
					local stype = fields[5] or ""
					local scheme
					if stype == "_smb._tcp" then
						scheme = "smb"
					elseif stype == "_ftp._tcp" then
						scheme = "ftp"
					elseif stype == "_sftp-ssh._tcp" then
						scheme = "sftp"
					end
					local name = (fields[4] or ""):gsub("\\(%d%d%d)", function(d)
						return string.char(tonumber(d))
					end)
					local hostname = (fields[7] or ""):gsub("%.$", "")
					local address = fields[8] or ""
					local port = fields[9] or ""
					local host = address ~= "" and address or hostname
					if scheme and host ~= "" then
						local default_port = scheme == "smb" and "445" or (scheme == "ftp" and "21" or "22")
						local port_part = (port ~= "" and port ~= default_port) and (":" .. port) or ""
						local key = scheme .. "|" .. host:lower() .. "|" .. (port ~= "" and port or default_port)
						if not seen[key] then
							seen[key] = true
							local hostport = host .. port_part
							local label = "[" .. scheme:upper() .. "] " .. (name ~= "" and name or host) .. " @ " .. hostport
							endpoints[#endpoints + 1] = {
								scheme = scheme,
								host = host,
								port = port ~= "" and tonumber(port) or nil,
								hostport = hostport,
								default_user = "",
								default_domain = "",
								initial_path = "",
								label = label,
							}
						end
					end
				end
			end
		end
	end
	for _, ep in ipairs(scan_lan_ftp()) do
		local key = ep.scheme .. "|" .. ep.host:lower() .. "|" .. tostring(ep.port or 21)
		if not seen[key] then
			seen[key] = true
			endpoints[#endpoints + 1] = ep
		end
	end
	local rank = { smb = 1, ftp = 2, sftp = 3 }
	table.sort(endpoints, function(a, b)
		if rank[a.scheme] ~= rank[b.scheme] then
			return rank[a.scheme] < rank[b.scheme]
		end
		return a.label:lower() < b.label:lower()
	end)
	return endpoints
end

local function split_hostport(hostport)
	if hostport:sub(1, 1) == "[" then
		local host, rest = hostport:match("^%[([^%]]+)%]:?(.*)$")
		if host then
			return host, rest ~= "" and tonumber(rest) or nil
		end
	end
	local host, port = hostport:match("^([^:]+):(%d+)$")
	if host then
		return host, tonumber(port)
	end
	return hostport, nil
end

local function manual_endpoint()
	local value, ev = ya.input {
		title = "Address (smb://host/share, ftp://host/path, sftp://host/path, or host):",
		pos = { "top-center", y = 3, w = 78 },
	}
	if ev ~= 1 or not value or trim(value) == "" then
		return nil
	end
	local raw = trim(value)
	local scheme
	if not raw:match("^%a[%w+.-]*://") then
		local keys = picker_keys()
		local idx = ya.which {
			cands = {
				{ on = keys[1], desc = "SMB (Windows/Samba share)" },
				{ on = keys[2], desc = "FTP server" },
				{ on = keys[3], desc = "SFTP (SSH) server" },
			},
		}
		if not idx then
			return nil
		end
		scheme = ({ "smb", "ftp", "sftp" })[idx]
		raw = scheme .. "://" .. raw
	end
	local s, userinfo, hostport, path = split_uri(raw)
	scheme = s and s:lower() or scheme
	if scheme ~= "smb" and scheme ~= "sftp" and scheme ~= "ftp" then
		fail("Unsupported URL scheme (use smb://, sftp://, or ftp://)")
		return nil
	end
	if not hostport or hostport == "" then
		fail("Missing server address")
		return nil
	end
	if userinfo and userinfo:find(":", 1, true) then
		fail("Do not include a password in the URL; you'll be prompted when mounting")
		return nil
	end
	local default_user, default_domain = parse_userinfo(raw)
	local host, port = split_hostport(hostport)
	local decoded_path = path and percent_decode(path) or ""
	return {
		scheme = scheme,
		host = host,
		port = port,
		hostport = hostport,
		default_user = default_user,
		default_domain = default_domain,
		initial_path = decoded_path,
		label = scheme:upper() .. " " .. hostport,
		manual = true,
	}
end

local function pick_endpoint()
	set_status("Searching network services...")
	local endpoints = discover_services()
	local keys = picker_keys()
	local cands = { { on = keys[1], desc = "Enter address manually" } }
	local choices = {}
	for _, ep in ipairs(endpoints) do
		local idx = #cands + 1
		if idx > #keys then
			break
		end
		cands[idx] = { on = keys[idx], desc = ep.label }
		choices[idx - 1] = ep
	end
	set_status(#endpoints == 0 and "No services found; enter address manually" or "Select a network service")
	local idx = ya.which { cands = cands }
	if not idx then
		return nil
	end
	if idx == 1 then
		return manual_endpoint()
	end
	return choices[idx - 1]
end

local function browse_smb_endpoint(ep)
	local host, hostport = ep.host, ep.hostport
	local share_name, start_sub, creds
	local initial = trim(ep.initial_path or ""):gsub("^/+", "")
	local first, rest = initial:match("^([^/]*)/?(.*)$")
	if first and first ~= "" then
		share_name = percent_decode(first)
		start_sub = normalize_remote_path(rest or "")
	else
		set_status("Listing shares on " .. host .. "...")
		local shares, sc, serr = smb_list_shares(host, ep.port, { user = ep.default_user, domain = ep.default_domain })
		if not shares then
			if serr == "cancelled" or not serr then
				set_status("Cancelled")
			else
				fail("SMB browse failed: " .. tostring(serr))
			end
			return
		end
		local keys = picker_keys()
		local cands = {}
		for i, s in ipairs(shares) do
			if i > #keys then
				break
			end
			local desc = s.name .. (s.comment ~= "" and (" - " .. s.comment) or "")
			cands[#cands + 1] = { on = keys[i], desc = desc }
		end
		set_status("Select SMB share on " .. host)
		local idx = ya.which { cands = cands }
		if not idx then
			set_status("Cancelled")
			return
		end
		share_name = shares[idx].name
		start_sub = "/"
		creds = sc
	end

	local mount_url = "smb://" .. hostport .. "/" .. url_encode(share_name)
	local before = gvfs_snapshot()
	local opts = {
		user = creds and creds.user or ep.default_user or "",
		domain = creds and creds.domain or ep.default_domain or "",
	}
	if creds and creds.password ~= nil then
		opts.password = creds.password
	end
	set_status("Mounting SMB share...")
	local ok, err, info = mount_network_url("smb", mount_url, opts)
	if not ok then
		if err then
			fail("SMB mount failed: " .. tostring(err))
		else
			set_status("Cancelled")
		end
		return
	end
	local root = find_gio_mount_root("smb", mount_url, info)
	if not root then
		fail("Mounted, but could not locate its mount path")
		return
	end
	local temporary = not before[root]
	local function cleanup()
		if temporary then
			temporary = false
			gio_unmount_root(mount_url, info)
		end
	end
	local chosen, berr = browse_remote_folders(mount_url, info, start_sub, share_name .. " on " .. host)
	if not chosen then
		cleanup()
		if berr then
			fail("Browse failed: " .. tostring(berr))
		else
			set_status("Cancelled")
		end
		return
	end

	local final_url = "smb://" .. hostport .. "/" .. url_encode(share_name) .. encode_remote_path(chosen)
	final_url = effective_url(final_url, info.user or "", info.domain or "")
	local default_name = share_name
	if chosen ~= "/" then
		default_name = chosen:match("([^/]+)$") or share_name
	end
	local name, ev = ya.input {
		title = "Display name (optional):",
		pos = { "top-center", y = 3, w = 64 },
		value = default_name,
	}
	if ev ~= 1 then
		cleanup()
		set_status("Cancelled")
		return
	end
	local display_name = trim(name)
	local id = remote_entry_id(final_url)
	local cfg = load_config()
	for _, entry in ipairs(cfg.smb) do
		if type(entry) == "table" and type(entry.url) == "string" and remote_entry_id(entry.url) == id then
			cleanup()
			update_items(collect(get_show_internal()), "smbcfg:" .. id)
			refresh_detail(true)
			set_status("Share is already saved")
			return
		end
	end
	cfg.smb[#cfg.smb + 1] = {
		url = final_url,
		user = info.user or "",
		domain = info.domain or "",
		name = display_name,
	}
	local saved, serr = save_config(cfg)
	if not saved then
		cleanup()
		fail("Failed to save config: " .. tostring(serr))
		return
	end
	update_items(collect(get_show_internal()), "smbcfg:" .. id)
	refresh_detail(true)
	set_status("Saved share")
end

local function browse_remote_endpoint(ep)
	local scheme, hostport = ep.scheme, ep.hostport
	local mount_url = scheme .. "://" .. hostport .. "/"
	local start_sub = normalize_remote_path(ep.initial_path or "/")
	local before = gvfs_snapshot()
	set_status("Mounting " .. scheme:upper() .. " server...")
	local ok, err, info = mount_network_url(scheme, mount_url, {
		user = ep.default_user or "",
		domain = "",
	})
	if not ok then
		if err then
			fail(scheme:upper() .. " mount failed: " .. tostring(err))
		else
			set_status("Cancelled")
		end
		return
	end
	local root = find_gio_mount_root(scheme, mount_url, info)
	if not root then
		fail("Mounted, but could not locate its mount path")
		return
	end
	local temporary = not before[root]
	local function cleanup()
		if temporary then
			temporary = false
			gio_unmount_root(mount_url, info)
		end
	end
	local title = (info.user ~= "" and (info.user .. "@") or "") .. hostport
	local chosen, berr = browse_remote_folders(mount_url, info, start_sub, title)
	if not chosen then
		cleanup()
		if berr then
			fail("Browse failed: " .. tostring(berr))
		else
			set_status("Cancelled")
		end
		return
	end

	local encoded = encode_remote_path(chosen)
	local final_url = scheme .. "://" .. hostport .. (encoded == "" and "/" or encoded)
	final_url = effective_url(final_url, info.user or "", nil)
	local default_name = hostport
	if chosen ~= "/" then
		default_name = chosen:match("([^/]+)$") or hostport
	end
	local name, ev = ya.input {
		title = "Display name (optional):",
		pos = { "top-center", y = 3, w = 64 },
		value = default_name,
	}
	if ev ~= 1 then
		cleanup()
		set_status("Cancelled")
		return
	end
	local display_name = trim(name)
	local id = remote_entry_id(final_url)
	local cfg = load_config()
	for _, entry in ipairs(cfg.remote) do
		if type(entry) == "table" and type(entry.url) == "string" and remote_entry_id(entry.url) == id then
			cleanup()
			update_items(collect(get_show_internal()), "remotecfg:" .. id)
			refresh_detail(true)
			set_status("Share is already saved")
			return
		end
	end
	cfg.remote[#cfg.remote + 1] = {
		url = final_url,
		user = info.user or "",
		name = display_name,
	}
	local saved, serr = save_config(cfg)
	if not saved then
		cleanup()
		fail("Failed to save config: " .. tostring(serr))
		return
	end
	update_items(collect(get_show_internal()), "remotecfg:" .. id)
	refresh_detail(true)
	set_status("Saved share")
end

local function browse_network()
	local ep = pick_endpoint()
	if not ep then
		set_status("Cancelled")
		return
	end
	if ep.scheme == "smb" then
		browse_smb_endpoint(ep)
	else
		browse_remote_endpoint(ep)
	end
end

local function forget_item(item)
	if not item then
		fail("No item selected")
		return
	end
	if (item.kind ~= "smb" and item.kind ~= "remote") or not item.saved then
		fail("Only saved shares can be forgotten")
		return
	end
	local cfg = load_config()
	local list_name = item.kind == "smb" and "smb" or "remote"
	local idx
	for i, entry in ipairs(cfg[list_name]) do
		if type(entry) == "table" and entry.url == item.config_url then
			idx = i
			break
		end
	end
	if not idx then
		fail("Share is not in the saved list")
		return
	end
	local answer = ya.confirm {
		pos = { "center", w = 64, h = 9 },
		title = "Forget saved share?",
		body = "Only removes it from the saved list; files/mounts stay.\n" .. (item.config_url or item.name or ""),
	}
	if not answer then
		set_status("Cancelled")
		return
	end
	table.remove(cfg[list_name], idx)
	local ok, err = save_config(cfg)
	if not ok then
		fail("Failed to save config: " .. tostring(err))
		return
	end
	update_items(collect(get_show_internal()))
	refresh_detail(true)
	set_status("Removed saved entry")
end

local function copy_item_path(item)
	if not item then
		fail("No item selected")
		return
	end
	local text = item.path or item.gio_uri or item.config_url or item.device or item.name
	if not text or text == "" then
		fail("Selected item has no path to copy")
		return
	end
	local ok, err = pcall(ya.clipboard, text)
	if not ok then
		fail("Copy failed: " .. tostring(err))
		return
	end
	set_status("Copied: " .. text)
end

function M:entry(job)
	if job.args and job.args[1] == "refresh" then
		update_items(collect(get_show_internal()))
		return
	end
	init_state()

	local session = { closed = false, busy = false, data_seq = 0 }
	local navigate_to
	local open_tab
	local data_mutations = {
		refresh = true,
		internal = true,
		add = true,
		browse = true,
		mount = true,
		unmount = true,
		eject = true,
		lock = true,
		go = true,
		tab = true,
		forget = true,
	}

	local function handle(run)
		if run == "quit" then
			session.closed = true
		elseif run == "up" then
			update_cursor(-1)
			refresh_detail(true)
		elseif run == "down" then
			update_cursor(1)
			refresh_detail(true)
		elseif run == "refresh" then
			local cur = active_item()
			refresh_data(cur and cur.key or nil)
			set_status("Refreshed")
		elseif run == "filter" then
			local value, ev = ya.input {
				title = "Filter (clear to show all):",
				pos = { "top-center", y = 3, w = 60 },
				value = get_filter(),
			}
			if ev == 1 then
				set_filter(trim(value or ""))
				refresh_detail(true)
			else
				set_status("Cancelled")
			end
		elseif run == "internal" then
			local next_val = not get_show_internal()
			set_show_internal(next_val)
			local cur = active_item()
			refresh_data(cur and cur.key or nil)
			set_status("Internal drives " .. (next_val and "shown" or "hidden"))
		elseif run == "add" then
			add_share()
		elseif run == "browse" then
			browse_network()
		elseif run == "copy" then
			copy_item_path(active_item())
		elseif run == "forget" then
			forget_item(active_item())
		else
			local item = active_item()
			if not item then
				fail("No item selected")
			elseif run == "go" then
				if not item.mounted then
					set_status("Mounting " .. (item.name or "") .. "...")
				end
				local ok, res = mount_item(item)
				if ok and res and res.path then
					navigate_to = res.path
					session.closed = true
				elseif not ok and res then
					fail("Cannot open: " .. tostring(res))
				elseif not ok then
					set_status("Cancelled")
				else
					fail("Mounted, but no mount path is available")
				end
			elseif run == "tab" then
				local ok, res = mount_item(item)
				if ok and res and res.path then
					open_tab = res.path
					session.closed = true
				elseif not ok and res then
					fail("Cannot open: " .. tostring(res))
				elseif not ok then
					set_status("Cancelled")
				else
					fail("Mounted, but no mount path is available")
				end
			elseif run == "mount" then
				if item.mounted then
					set_status("Already mounted at " .. (item.path or ""))
				else
					set_status("Mounting " .. (item.name or "") .. "...")
					local ok, res = mount_item(item)
					if ok then
						refresh_detail(true)
						local r = active_item() or res
						set_status("Mounted " .. (r.name or item.name or "") .. (r.path and (" at " .. r.path) or ""))
					elseif res then
						fail("Mount failed: " .. tostring(res))
					else
						set_status("Cancelled")
					end
				end
			elseif run == "unmount" then
				if not item.mounted then
					if item.kind == "luks" and item.unlocked then
						local ok, res = lock_luks(item)
						if ok then
							refresh_detail(true)
							set_status("Locked " .. (item.name or ""))
						else
							fail("Lock failed: " .. tostring(res))
						end
					else
						set_status("Not mounted")
					end
				else
					set_status("Unmounting " .. (item.name or "") .. "...")
					local ok, res = unmount_item(item)
					if ok then
						refresh_detail(true)
						set_status("Unmounted " .. (item.name or ""))
					else
						fail("Unmount failed: " .. tostring(res))
					end
				end
			elseif run == "eject" then
				set_status("Ejecting " .. (item.name or "") .. "...")
				local ok, res = eject_item(item)
				if ok then
					refresh_detail(true)
					set_status("Ejected " .. (item.name or ""))
				else
					fail("Eject failed: " .. tostring(res))
				end
			elseif run == "lock" then
				local ok, res = lock_luks(item)
				if ok then
					refresh_detail(true)
					set_status("Locked " .. (item.name or ""))
				else
					fail("Lock failed: " .. tostring(res))
				end
			end
		end
	end

	local function consumer()
		while not session.closed do
			local idx = ya.which { cands = self.keys, silent = true }
			local cand = idx and self.keys[idx]
			if cand then
				if data_mutations[cand.run] then
					session.data_seq = session.data_seq + 1
				end
				session.busy = true
				local ok, err = pcall(handle, cand.run)
				session.busy = false
				if not ok then
					fail(tostring(err))
				end
			end
		end
	end

	local detail_done = -1
	local function detail_worker()
		while not session.closed do
			local version, with_df = detail_request()
			if version ~= detail_done then
				local item = active_item()
				if not item then
					set_detail("")
					detail_done = version
				else
					local key = item.key or item.config_url or item.name or ""
					local text = build_detail(item, with_df)
					if not session.closed then
						local cur = active_item()
						local cur_key = cur and (cur.key or cur.config_url or cur.name or "")
						if detail_request() == version and cur_key == key then
							set_detail(text)
							detail_done = version
						end
					end
				end
			else
				ya.sleep(0.05)
			end
		end
	end

	local function poller()
		if not session.closed then
			local seq = session.data_seq
			local items = collect(get_show_internal())
			if not session.closed and seq == session.data_seq then
				local cur = active_item()
				update_items(items, cur and cur.key or nil)
				refresh_detail(true)
			end
		end
		local ticks = 0
		local cycles = 0
		local status_ticks = 0
		while not session.closed do
			ya.sleep(0.1)
			ticks = ticks + 1
			if not session.busy then
				status_ticks = status_ticks + 1
				if status_ticks >= 5 then
					status_ticks = 0
					expire_status(1)
				end
			end
			if not session.closed and not session.busy and ticks >= 15 then
				ticks = 0
				cycles = cycles + 1
				local cur = active_item()
				local items = collect(get_show_internal())
				local changed = update_items(items, cur and cur.key or nil)
				if changed or cycles % 4 == 0 then
					refresh_detail(true)
				end
			end
		end
	end

	ya.join(consumer, poller, detail_worker)
	toggle_ui()
	if open_tab then
		ya.emit("tab_create", { open_tab })
	elseif navigate_to then
		ya.emit("cd", { navigate_to })
	end
end

function M:reflow()
	return { self }
end

local function visible_list(self)
	return filter_items(self.items, self.filter)
end

local function footer_text(item, show_internal, width)
	local hints = {}
	local function add(text, prio)
		hints[#hints + 1] = { text = text, prio = prio or 5 }
	end
	if item then
		if item.kind == "luks" and item.locked then
			add("Enter unlock+mount", 1)
		else
			add("Enter go", 1)
		end
		if item.kind == "luks" then
			if item.locked then
				add("m unlock", 2)
			elseif item.mounted then
				add("u unmount", 2)
			else
				add("m mount", 2)
			end
			if not item.locked then
				add("L lock", 2)
			end
		elseif item.mounted then
			add("u unmount", 2)
		else
			add("m mount", 2)
		end
		if item.kind == "disk" and not item.internal then
			add("e eject", 4)
		end
		if item.saved and item.config_url and (item.kind == "smb" or item.kind == "remote") then
			add("d forget", 4)
		end
		local copyable = item.path or item.gio_uri or item.config_url or item.device or item.name
		if copyable and copyable ~= "" then
			add("c copy", 4)
		end
		add("t tab", 5)
	end
	add("a add", 2)
	add("n net", 2)
	add("/ filter", 3)
	add("i internal:" .. (show_internal and "on" or "off"), 3)
	add("q close", 1)

	width = tonumber(width) or 0
	if width <= 0 then
		local parts = {}
		for _, h in ipairs(hints) do
			parts[#parts + 1] = h.text
		end
		return table.concat(parts, "  ")
	end
	local order = {}
	for i, h in ipairs(hints) do
		order[i] = { idx = i, hint = h }
	end
	table.sort(order, function(a, b)
		if a.hint.prio ~= b.hint.prio then
			return a.hint.prio < b.hint.prio
		end
		return a.idx < b.idx
	end)
	local chosen, used = {}, 0
	for _, entry in ipairs(order) do
		local sep = #chosen > 0 and 2 or 0
		local len = #entry.hint.text + sep
		if used + len <= width then
			chosen[entry.idx] = entry.hint.text
			used = used + len
		end
	end
	local parts = {}
	for i = 1, #hints do
		if chosen[i] then
			parts[#parts + 1] = chosen[i]
		end
	end
	return table.concat(parts, "  ")
end

function M:redraw()
	local vis = visible_list(self)
	local inner = self._area:pad(ui.Pad(1, 2, 1, 2))
	local name_w, type_w, status_w = 24, 5, 9
	local path_w = math.max(4, inner.w - name_w - type_w - status_w - 6)
	local rows = {}
	local selected_row
	local cursor = self.cursor or 0
	local group_defs = {
		{ kind = "disk", internal = false, title = "External drives" },
		{ kind = "disk", internal = true, title = "Internal drives" },
		{ kind = "phone", title = "Phones & cameras" },
		{ kind = "smb", title = "Network (SMB)" },
		{ kind = "remote", title = "Network (SFTP/FTP)" },
		{ kind = "luks", title = "Encrypted (LUKS)" },
	}
	local header_style = ui.Style():bold():fg("blue")
	local first_group = true
	for _, g in ipairs(group_defs) do
		local group = {}
		for i, it in ipairs(vis) do
			local match = it.kind == g.kind
			if match and g.internal ~= nil then
				match = (it.internal == true) == g.internal
			end
			if match then
				group[#group + 1] = { idx = i, item = it }
			end
		end
		if #group > 0 then
			if not first_group then
				rows[#rows + 1] = ui.Row { "", "", "", "" }
			end
			first_group = false
			rows[#rows + 1] = ui.Row { ui.Span("-- " .. g.title .. " --"):style(header_style), "", "", "" }
			for _, entry in ipairs(group) do
				local it = entry.item
				local row_idx = #rows
				if entry.idx == cursor + 1 then
					selected_row = row_idx
				end
				local status
				if it.kind == "luks" then
					status = it.locked and "locked" or (it.mounted and "mounted" or "unlocked")
				else
					status = it.mounted and "mounted" or "unmounted"
				end
				local path = it.path or it.config_url or it.gio_uri or it.device or ""
				rows[#rows + 1] = ui.Row {
					ui.truncate(it.name or "", { max = 24 }),
					ui.truncate(it.type_label or "", { max = 5 }),
					ui.truncate(status, { max = 9 }),
					ui.truncate(path, { max = path_w }),
				}
			end
		end
	end
	if #rows == 0 then
		if self.filter and self.filter ~= "" then
			rows[#rows + 1] = ui.Row { "No matches", "", "", "Clear filter with /" }
		else
			rows[#rows + 1] = ui.Row { "No devices", "", "", "Connect USB / phone, add share (a), or browse (n)" }
		end
	end

	local line_count = inner.h >= 4 and 2 or 0
	local table_h = math.max(1, inner.h - line_count)
	local table_area = ui.Rect { x = inner.x, y = inner.y, w = inner.w, h = table_h }

	local body_h = math.max(1, table_h - 1)
	if #rows > body_h and selected_row then
		local max_start = math.max(1, #rows - body_h + 1)
		local start = math.max(1, math.min(selected_row - math.floor(body_h / 2), max_start))
		local window = {}
		for i = start, math.min(#rows, start + body_h - 1) do
			window[#window + 1] = rows[i]
		end
		rows = window
		selected_row = selected_row - start + 1
	end

	local footer = (self.status and self.status ~= "") and self.status
		or footer_text(vis[cursor + 1], self.show_internal, inner.w)
	local footer_style = self.status_level == "error" and ui.Style():fg("red") or ui.Style():fg("blue")
	local detail = self.detail or ""

	local title = " Storage"
	if self.show_internal then
		title = title .. " [all drives]"
	end
	if self.filter and self.filter ~= "" then
		title = title .. " [filter: " .. self.filter .. "]"
	end
	title = title .. " "

	local table = ui.Table(rows)
		:area(table_area)
		:header(ui.Row({ "Name", "Type", "Status", "Path" }):style(ui.Style():bold()))
		:row_style(ui.Style():fg("blue"):underline())
		:spacing(2)
		:widths {
			ui.Constraint.Length(name_w),
			ui.Constraint.Length(type_w),
			ui.Constraint.Length(status_w),
			ui.Constraint.Length(path_w),
		}
	if selected_row then
		table:row(selected_row)
	end

	local widgets = {
		ui.Clear(self._area),
		ui.Border(ui.Edge.ALL)
			:area(self._area)
			:style(ui.Style():fg("blue"))
			:title(ui.Line(title):align(ui.Align.CENTER)),
		table,
	}
	if line_count > 0 then
		local detail_rect = ui.Rect { x = inner.x, y = inner.y + table_h, w = inner.w, h = 1 }
		local footer_rect = ui.Rect { x = inner.x, y = inner.y + table_h + 1, w = inner.w, h = 1 }
		widgets[#widgets + 1] = ui.Line(ui.truncate(detail, { max = inner.w })):area(detail_rect):style(ui.Style():dim())
		widgets[#widgets + 1] = ui.Line(ui.truncate(footer, { max = inner.w })):area(footer_rect):style(footer_style)
	end
	return widgets
end

function M:click() end

function M:scroll() end

return M
