-------------------------------------------------------------------------------
--  PallyPower Integration  (WoW Forever)
--
--  Hover an EllesmereUI or DaylightUI player, target, party or raid frame and:
--    mouse wheel   picks the blessing for that player (a preview: once you
--                  cast it, it becomes your PallyPower assignment and syncs);
--                  optionally with Shift, Ctrl or Alt held
--    cast click    casts the picked blessing on them (middle-click by
--                  default; button 4/5 or a modifier + click in the settings)
--  An icon on the frame shows the pick and how long your blessing has left
--  (green: yours is on them, yellow: yours is running out, red: yours is
--  missing, greyed: not yours to keep up); tooltip lines show which
--  paladin cast each blessing.
--  Works in combat: the choices for every group member are prepared out of
--  combat, and the wheel steps through them in secure code. Optionally hides
--  PallyPower's own bar.
--
--  Uses only PallyPower's public methods and saved assignment table. Finds
--  EllesmereUI's frames through their group headers and the standard
--  ClickCastFrames table, and DaylightUI's through its public API
--  (DaylightUI.API.Frames / FrameMade). Nothing in any of them is changed;
--  PallyPower's UpdateLayout/UpdateRoster get a post-hook so we know when to rebuild.
-------------------------------------------------------------------------------
local ADDON, ns = ...
local PP = PallyPower
if not (PP and PP.isForever) then return end

local CreateFrame, InCombatLockdown, IsInRaid, IsInGroup = CreateFrame, InCombatLockdown, IsInRaid, IsInGroup
local GetTime, C_AddOns, C_Timer = GetTime, C_AddOns, C_Timer
local issecret = _G.issecretvalue or function() return false end

local WHEEL_BUTTON = "PallyPowerIntegrationWheel"
local NONE_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local EUI_SWIPE = "Interface\\AddOns\\EllesmereUI\\media\\white-square.png"

local function IsLoaded(name)
	return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name) or false
end

-- Which unit frame suites are here. EllesmereUI's settings and visibility
-- checklist are used when it's loaded; DaylightUI gets its own settings page.
local function HasEUI() return type(EllesmereUI) == "table" end
local function DUIAPI()
	local DUI = _G.DaylightUI
	local API = type(DUI) == "table" and DUI.API
	return type(API) == "table" and API.major == 1 and API or nil
end
ns.HasEUI, ns.DUIAPI = HasEUI, DUIAPI

-------------------------------------------------------------------------------
--  Settings
-------------------------------------------------------------------------------
ns.DEFAULTS = {
	enabled      = true,          -- hover, wheel and click-to-cast on unit frames
	hideBar      = true,          -- hide PallyPower's own buff bar
	-- bindings
	castButton   = "3",           -- key into ns.CAST_BUTTONS: [modifier-]mouse button
	wheelMod     = "",            -- key into ns.WHEEL_MODS: modifier held while scrolling
	-- visibility (EllesmereUI's visibility modes)
	visibility   = "mouseover",   -- mouseover = only the frame under the mouse
	hoverAlways  = true,          -- with a condition: the hovered frame shows its icon anyway
	-- position
	anchor       = "RIGHT",       -- key into ns.ANCHORS
	x            = -3,
	y            = 0,
	size         = 0,             -- 0 = fit the frame (or the portrait)
	-- style
	borderSize   = 1,
	borderColor  = {r = 0, g = 0, b = 0, a = 1},
	showMissing  = true,          -- border turns this color when the player lacks your blessing
	missingColor = {r = 0.9, g = 0.15, b = 0.15, a = 1},
	showMine     = true,          -- border turns this color when the blessing on them is yours
	mineColor    = {r = 0.2, g = 0.85, b = 0.2, a = 1},
	showExpiring = true,          -- ...and this color once yours has little time left
	expiringSecs = 30,
	expiringColor = {r = 1, g = 0.85, b = 0.1, a = 1},
	dimOthers    = true,          -- grey icon when it isn't yours to keep up
	tellReplaced = true,          -- /say when your cast replaces another paladin's blessing
	-- cooldown (your blessing's remaining time on that player)
	cdSwipe      = true,
	cdText       = true,
	cdThreshold  = 0,             -- minutes; timer text only below this (0 = always)
	cdTextSize   = 10,
	cdTextColor  = {r = 1, g = 1, b = 1, a = 1},
	cdTextPos    = "CENTER",
	cdTextX      = 0,
	cdTextY      = 0,
	-- who cast which blessing, shown while hovering a frame
	casters      = "tooltip",     -- key into ns.CASTER_MODES
}

ns.CASTER_MODES = {tooltip = "Tooltip lines", off = "Off"}
ns.CASTER_MODE_ORDER = {"tooltip", "off"}

-- key -> { label, icon point, frame point }
ns.ANCHORS = {
	PORTRAIT    = {"Portrait",            "CENTER",      "CENTER"},
	LEFT        = {"Inside left",         "LEFT",        "LEFT"},
	RIGHT       = {"Inside right",        "RIGHT",       "RIGHT"},
	CENTER      = {"Center",              "CENTER",      "CENTER"},
	TOP         = {"Inside top",          "TOP",         "TOP"},
	BOTTOM      = {"Inside bottom",       "BOTTOM",      "BOTTOM"},
	TOPLEFT     = {"Inside top left",     "TOPLEFT",     "TOPLEFT"},
	TOPRIGHT    = {"Inside top right",    "TOPRIGHT",    "TOPRIGHT"},
	BOTTOMLEFT  = {"Inside bottom left",  "BOTTOMLEFT",  "BOTTOMLEFT"},
	BOTTOMRIGHT = {"Inside bottom right", "BOTTOMRIGHT", "BOTTOMRIGHT"},
	OUT_LEFT    = {"Outside left",        "RIGHT",       "LEFT"},
	OUT_RIGHT   = {"Outside right",       "LEFT",        "RIGHT"},
	OUT_TOP     = {"Above",               "BOTTOM",      "TOP"},
	OUT_BOTTOM  = {"Below",               "TOP",         "BOTTOM"},
}
ns.ANCHOR_ORDER = {
	"PORTRAIT", "---", "RIGHT", "LEFT", "CENTER", "TOP", "BOTTOM",
	"TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT",
	"---", "OUT_RIGHT", "OUT_LEFT", "OUT_TOP", "OUT_BOTTOM",
}

-- The click that casts: "[modifier-]button", the prefix and suffix of the secure
-- action attributes (shift-type1, spell3, ...). Plain left and right click stay
-- with the unit frame (targeting, the menu), so those only come with a modifier.
ns.CAST_BUTTONS = {
	["3"] = "Middle Click", ["4"] = "Mouse Button 4", ["5"] = "Mouse Button 5",
	["shift-1"] = "Shift + Left Click", ["ctrl-1"] = "Ctrl + Left Click", ["alt-1"] = "Alt + Left Click",
	["shift-2"] = "Shift + Right Click", ["ctrl-2"] = "Ctrl + Right Click", ["alt-2"] = "Alt + Right Click",
	["shift-3"] = "Shift + Middle Click", ["ctrl-3"] = "Ctrl + Middle Click", ["alt-3"] = "Alt + Middle Click",
}
ns.CAST_BUTTON_ORDER = {
	"3", "4", "5", "---",
	"shift-1", "ctrl-1", "alt-1", "---",
	"shift-2", "ctrl-2", "alt-2", "---",
	"shift-3", "ctrl-3", "alt-3",
}

-- Modifier held while scrolling; the prefix of the override binding key.
ns.WHEEL_MODS = {[""] = "None", ["SHIFT-"] = "Shift", ["CTRL-"] = "Ctrl", ["ALT-"] = "Alt"}
ns.WHEEL_MOD_ORDER = {"", "SHIFT-", "CTRL-", "ALT-"}

ns.TEXT_POINTS = {
	CENTER = "Center", TOP = "Top", BOTTOM = "Bottom", LEFT = "Left", RIGHT = "Right",
	TOPLEFT = "Top left", TOPRIGHT = "Top right", BOTTOMLEFT = "Bottom left", BOTTOMRIGHT = "Bottom right",
}
ns.TEXT_POINT_ORDER = {"CENTER", "TOP", "BOTTOM", "LEFT", "RIGHT", "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT"}

local function CopyDefault(v)
	if type(v) ~= "table" then return v end
	local t = {}
	for k, x in pairs(v) do t[k] = x end
	return t
end
ns.CopyDefault = CopyDefault

-- Until 1.2 the addon's folder was PallyPower_EllesmereUI, with its settings in
-- PallyPowerEUIDB. When both folders are installed, the old one loads first
-- (alphabetical), so its settings are here to copy once.
local OLD_ADDON = "PallyPower_EllesmereUI"
local oldLoaded = IsLoaded(OLD_ADDON)

local db
function ns.DB()
	if not db then
		if type(PallyPowerIntegrationDB) ~= "table" and type(PallyPowerEUIDB) == "table" then
			PallyPowerIntegrationDB = {}
			for k, v in pairs(PallyPowerEUIDB) do PallyPowerIntegrationDB[k] = CopyDefault(v) end
		end
		PallyPowerIntegrationDB = type(PallyPowerIntegrationDB) == "table" and PallyPowerIntegrationDB or {}
		db = PallyPowerIntegrationDB
		-- 1.0: "showIcon = false" became the "never" visibility
		if db.showIcon == false and db.visibility == nil then db.visibility = "never" end
		db.showIcon = nil
		for k, v in pairs(ns.DEFAULTS) do
			if db[k] == nil or type(db[k]) ~= type(v) then db[k] = CopyDefault(v) end
		end
		if not ns.ANCHORS[db.anchor] then db.anchor = ns.DEFAULTS.anchor end
		if not ns.TEXT_POINTS[db.cdTextPos] then db.cdTextPos = ns.DEFAULTS.cdTextPos end
		if not ns.CAST_BUTTONS[db.castButton] then db.castButton = ns.DEFAULTS.castButton end
		if not ns.WHEEL_MODS[db.wheelMod] then db.wheelMod = ns.DEFAULTS.wheelMod end
		if not ns.CASTER_MODES[db.casters] then db.casters = ns.DEFAULTS.casters end
	end
	return db
end

function ns.ResetDB()
	local d = ns.DB()
	for k in pairs(d) do d[k] = nil end
	for k, v in pairs(ns.DEFAULTS) do d[k] = CopyDefault(v) end
end

local header, wheel
local wrapped = {}      -- unit frame -> true once our secure scripts are on it
local icons = {}        -- unit frame -> our icon frame (a child of it)
ns.icons = icons
local cache = {}        -- unit token -> { name, classID, list = { {b, spell, icon, track} }, k }
local applied = {}      -- unit token -> number of entries written to the header
local refreshing = false
-- Wheel picks not cast yet: player name -> blessing number (0 = the class blessing).
-- The pick is only a preview until you cast it; then it becomes your assignment.
local previews = {}
local dirty = false
local hoverFrame

-------------------------------------------------------------------------------
--  PallyPower access (public methods and its saved assignment table only)
-------------------------------------------------------------------------------
local function FramesLoaded()
	return IsLoaded("EllesmereUIRaidFrames") or IsLoaded("EllesmereUIUnitFrames")
		or (IsLoaded("DaylightUI_UnitFrames") and DUIAPI() ~= nil)
end

-- A paladin PallyPower is enabled for and has already scanned (CanBuff errors until then).
local function PallyReady()
	if UnitClassBase("player") ~= "PALADIN" then return false end
	if not (PP.opt and PP.opt.enabled and PP.player) then return false end
	return (pcall(PP.CanBuff, PP, PP.player, 1))
end

local function Active()
	return ns.DB().enabled and FramesLoaded() and PallyReady()
end

-- A unit's name, or nil when the client keeps it secret (some instances, combat):
-- secret strings can't be compared or used as table keys.
local function SafeName(unit, full)
	local name
	if full then name = GetUnitName(unit, true) else name = UnitName(unit) end
	if name == nil or issecret(name) then return nil end
	return name
end

local function UnitInfo(unit)
	if not unit or not UnitExists(unit) or not UnitIsPlayer(unit) then return end
	local name = SafeName(unit, true)
	local classID = PP:GetClassID((UnitClassBase(unit)))
	if not name or not classID or classID < 1 then return end
	return name, classID
end

local function Assigned(name, classID)
	local mine = PallyPower_NormalAssignments and PallyPower_NormalAssignments[PP.player]
	return (mine and mine[classID] and mine[classID][name]) or 0
end

-- Who a cache entry is about right now: the target frame's player changes
-- whenever you retarget, so read it live.
local function Who(c)
	if c.target then return UnitInfo("target") end
	return c.name, c.classID
end

-- Your class (greater) blessing for classID.
local function ClassBlessing(classID)
	local _, greater = PP:GetSpellID(classID)
	return greater or 0
end

-- A pick as PallyPower stores it: your class blessing counts as 0 (no
-- individual assignment needed).
local function AsAssignment(classID, b)
	if b ~= 0 and b == ClassBlessing(classID) then return 0 end
	return b
end

-- Same as PallyPower's own (file-local) SetNormalBlessings: write the assignment,
-- then after 2 quiet seconds send it to the other paladins and redraw. A table
-- write plus a timer, so safe in combat.
local sendTimers = {}
local function Assign(name, classID, blessing)
	local me = PP.player
	PallyPower_NormalAssignments[me] = PallyPower_NormalAssignments[me] or {}
	PallyPower_NormalAssignments[me][classID] = PallyPower_NormalAssignments[me][classID] or {}
	PallyPower_NormalAssignments[me][classID][name] = (blessing ~= 0) and blessing or nil
	local key = classID .. ":" .. name
	if sendTimers[key] then sendTimers[key]:Cancel() end
	sendTimers[key] = C_Timer.NewTimer(2, function()
		sendTimers[key] = nil
		local t = PallyPower_NormalAssignments[me]
		if t and t[classID] and t[classID][name] then
			PP:SendNormalBlessings(me, classID, name)
		end
		PP:UpdateLayout()
	end)
end

-- Your blessing number b on the unit (either the normal or the greater version).
-- Returns "timed", start, duration | "present" | "missing" | nil (can't tell).
-- PallyPower:FindBuff already copes with auras the client hides in combat.
local wantedCache = {}
local function BlessingState(unit, b)
	if not b or b == 0 or type(PP.FindBuff) ~= "function" then return end
	local wanted = wantedCache[b]
	if not wanted then
		wanted = {}
		if PP.Spells and PP.Spells[b] then wanted[PP.Spells[b]] = true end
		if PP.GSpells and PP.GSpells[b] then wanted[PP.GSpells[b]] = true end
		wantedCache[b] = wanted
	end
	if not next(wanted) then return end
	local ok, name, remaining, duration = pcall(PP.FindBuff, PP, unit, wanted)
	if not ok or issecret(name) then return end
	if not name then
		if UnitIsDeadOrGhost(unit) or not UnitIsConnected(unit) then return end
		return "missing"
	end
	if issecret(remaining) or issecret(duration) then return "present" end
	if not remaining or remaining <= 0 or not duration or duration <= 0 then return "present" end
	return "timed", GetTime() - (duration - remaining), duration
end

-------------------------------------------------------------------------------
--  Secure snippets
--  All run in the header's restricted environment, so pp_hover is shared.
--  Header attributes, per unit token u:
--    n:u        number of choices      k:u    current choice (1..n)
--    s:u:k      spell to cast for choice k
--    pp-ta, pp-sa   the cast click's attribute names (e.g. type3 / spell3)
--    pp-wm          modifier for the wheel bindings ("" or "SHIFT-" ...)
--  Each frame we set a click on remembers its names in its own pp-ta / pp-sa,
--  so a changed setting (or a frame that stops being ours) drops the old click.
-------------------------------------------------------------------------------
local ENTER = [[
	local u = self:GetAttribute("unit")
	local n = u and control:GetAttribute("pp-on") and control:GetAttribute("n:" .. u)
	local ta, sa = control:GetAttribute("pp-ta"), control:GetAttribute("pp-sa")
	local ota, osa = self:GetAttribute("pp-ta"), self:GetAttribute("pp-sa")
	if ota and (not n or ota ~= ta) then
		self:SetAttribute(ota, nil)
		if osa then self:SetAttribute(osa, nil) end
		self:SetAttribute("pp-ta", nil)
		self:SetAttribute("pp-sa", nil)
	end
	-- not one of ours (pet, focus, disabled)
	if not n or not ta then return end
	pp_hover = self
	local k = control:GetAttribute("k:" .. u) or 1
	self:SetAttribute("pp-ta", ta)
	self:SetAttribute("pp-sa", sa)
	self:SetAttribute(ta, "spell")
	self:SetAttribute(sa, control:GetAttribute("s:" .. u .. ":" .. k))
	local wm = control:GetAttribute("pp-wm") or ""
	control:SetBindingClick(true, wm .. "MOUSEWHEELUP", "]] .. WHEEL_BUTTON .. [[", "Up")
	control:SetBindingClick(true, wm .. "MOUSEWHEELDOWN", "]] .. WHEEL_BUTTON .. [[", "Down")
]]

local LEAVE = [[
	if pp_hover == self then pp_hover = nil end
	control:ClearBindings()
]]

-- Wheel up goes to the previous blessing, as on PallyPower's own player buttons.
local WHEEL = [[
	if down == false then return false end
	local f = pp_hover
	if not f or not f:IsUnderMouse(true) then
		pp_hover = nil
		control:ClearBindings()
		return false
	end
	local u = f:GetAttribute("unit")
	local n = u and control:GetAttribute("n:" .. u)
	if not n or n < 1 then return false end
	local k = control:GetAttribute("k:" .. u) or 1
	if button == "Up" then k = k - 1 else k = k + 1 end
	if k < 1 then k = n elseif k > n then k = 1 end
	control:SetAttribute("k:" .. u, k)
	local sa = f:GetAttribute("pp-sa")
	if sa then f:SetAttribute(sa, control:GetAttribute("s:" .. u .. ":" .. k)) end
	return false
]]

-------------------------------------------------------------------------------
--  The blessing icon (also used by the settings preview)
-------------------------------------------------------------------------------
function ns.NewIcon(parent)
	local o = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	o:EnableMouse(false)
	o.icon = o:CreateTexture(nil, "ARTWORK")
	o.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	o.cd = CreateFrame("Cooldown", nil, o, "CooldownFrameTemplate")
	o.cd:SetAllPoints(o.icon)
	o.cd:SetDrawEdge(false)
	o.cd:SetDrawBling(false)
	pcall(o.cd.SetSwipeTexture, o.cd, IsLoaded("EllesmereUI") and EUI_SWIPE or WHITE)
	o:Hide()
	return o
end

-- The portrait shown on a unit frame (player/target style frames), if any:
-- EllesmereUI keeps it as f.Portrait, DaylightUI as f.portrait.
local function PortraitRegion(f)
	local p = rawget(f, "Portrait") or rawget(f, "portrait")
	local r = type(p) == "table" and (p.backdrop or p)
	if type(r) == "table" and r.IsShown and r:IsShown() then
		local w, h = r:GetSize()
		if w and h and w > 0 and h > 0 then return r end
	end
end

-- The timer font: on a DaylightUI frame DaylightUI's font, otherwise EllesmereUI's.
local duiFrames = {}    -- unit frame -> true for DaylightUI's
local function FontFor(f)
	local API = DUIAPI()
	if API and (duiFrames[f] or not HasEUI()) then
		local ok, path = pcall(API.Font)
		if ok and type(path) == "string" then return path, "OUTLINE" end
	end
	local EUI = EllesmereUI
	local path = HasEUI() and EUI.GetFontPath and EUI.GetFontPath("EllesmereUIUnitFrames")
	local flags = HasEUI() and EUI.GetFontOutlineFlag and EUI.GetFontOutlineFlag("EllesmereUIUnitFrames")
	return path or STANDARD_TEXT_FONT, flags or "OUTLINE"
end

-- The target frame faces the player frame, so the icon's spot is mirrored there.
local MIRROR = {LEFT = "RIGHT", RIGHT = "LEFT", TOPLEFT = "TOPRIGHT", TOPRIGHT = "TOPLEFT",
	BOTTOMLEFT = "BOTTOMRIGHT", BOTTOMRIGHT = "BOTTOMLEFT"}
local function Mirrored(f) return f:GetAttribute("unit") == "target" end
local function Flip(point, flip) return flip and MIRROR[point] or point end

-- Paints icon o on unit frame f.
--   texture, usable : the picked blessing's icon and whether you can cast it
--   state, start, duration : from BlessingState
--   owner : "mine" (you cast the one on them), "theirs" (yours to keep up, but another
--           paladin's is on them), "missing" (yours to keep up, not on them), "none"
--           (not yours to keep up, on them or not: greyed, timer still shown)
--           or nil (can't tell)
-- Returns the next time the icon needs a repaint (timer threshold, expiring), or nil.
function ns.PaintIcon(o, f, texture, usable, state, start, duration, owner)
	local d = ns.DB()
	local wake

	-- your blessing on them with little time left
	local expiring = false
	if owner == "mine" and state == "timed" and d.showExpiring then
		local remain = start + duration - GetTime()
		local secs = d.expiringSecs or 30
		if remain <= secs then
			expiring = true
		else
			wake = GetTime() + (remain - secs) + 0.05
		end
	end

	-- border and icon
	local bs = d.borderSize or 0
	if o._bs ~= bs then
		o:SetBackdrop(bs > 0 and {bgFile = WHITE, edgeFile = WHITE, edgeSize = bs} or {bgFile = WHITE})
		o._bs = bs
	end
	o:SetBackdropColor(0, 0, 0, 0.6)
	if bs > 0 then
		local c = d.borderColor
		if owner == "missing" and d.showMissing then
			c = d.missingColor
		elseif expiring then
			c = d.expiringColor
		elseif owner == "mine" and d.showMine then
			c = d.mineColor
		end
		o:SetBackdropBorderColor(c.r, c.g, c.b, c.a or 1)
	end
	o.icon:ClearAllPoints()
	o.icon:SetPoint("TOPLEFT", bs, -bs)
	o.icon:SetPoint("BOTTOMRIGHT", -bs, bs)
	o.icon:SetTexture(texture or NONE_ICON)
	o.icon:SetDesaturated(not usable or (owner == "none" and d.dimOthers))

	-- position and size
	local a = ns.ANCHORS[d.anchor] or ns.ANCHORS.RIGHT
	local target, p1, p2 = f, a[2], a[3]
	local auto
	if d.anchor == "PORTRAIT" then
		local pr = PortraitRegion(f)
		if pr then
			target = pr
			local w, h = pr:GetSize()
			auto = math.min(w, h)
		else
			-- no portrait on this frame (party/raid): a square at the frame's left edge
			p1, p2 = "LEFT", "LEFT"
			auto = f:GetHeight()
		end
	end
	local size = d.size or 0
	if size <= 0 then
		size = auto or math.max(14, math.min(24, (f:GetHeight() or 20) - 6))
	end
	local flip = Mirrored(f)
	o:ClearAllPoints()
	o:SetPoint(Flip(p1, flip), target, Flip(p2, flip), (flip and -1 or 1) * (d.x or 0), d.y or 0)
	o:SetSize(size, size)
	o:SetFrameLevel(math.max(f:GetFrameLevel(), target:GetFrameLevel()) + 20)

	-- cooldown: your blessing's time left on that player
	local cd = o.cd
	if state == "timed" and (d.cdSwipe or d.cdText) then
		-- The swipe looks like the frame's own buffs: both UIs shade the time
		-- that has passed in black at 60%; DaylightUI also uses a flat texture.
		cd:SetDrawSwipe(d.cdSwipe and true or false)
		if duiFrames[f] then cd:SetSwipeTexture(WHITE) end
		cd:SetSwipeColor(0, 0, 0, 0.6)
		cd:SetReverse(true)
		cd:SetCooldown(start, duration)
		local hideText = not d.cdText
		local thr = (d.cdThreshold or 0) * 60
		if d.cdText and thr > 0 then
			local remain = start + duration - GetTime()
			if remain > thr then
				hideText = true
				local at = GetTime() + (remain - thr) + 0.05
				if not wake or at < wake then wake = at end
			end
		end
		cd:SetHideCountdownNumbers(hideText)
		local fs = cd.GetCountdownFontString and cd:GetCountdownFontString()
		if fs then
			local path, flags = FontFor(f)
			fs:SetFont(path, d.cdTextSize or 10, flags)
			if flags == "" then fs:SetShadowOffset(1, -1) else fs:SetShadowOffset(0, 0) end
			local c = d.cdTextColor
			fs:SetTextColor(c.r, c.g, c.b, c.a or 1)
			fs:ClearAllPoints()
			local tp = Flip(d.cdTextPos or "CENTER", flip)
			fs:SetPoint(tp, o, tp, (flip and -1 or 1) * (d.cdTextX or 0), d.cdTextY or 0)
		end
		cd:Show()
	else
		cd:Clear()
		cd:Hide()
	end

	o:Show()
	return wake
end

-------------------------------------------------------------------------------
--  Which frames show their icon
-------------------------------------------------------------------------------
-- EllesmereUI's visibility checklist (Never / Always / Mouseover, match all or any,
-- Show and Hide lanes per condition), evaluated the way EUI's own modules do it.
-- Returns true (show), false (hide) or "mouseover" (show on the hovered frame only).
-- Without EllesmereUI: one condition from ns.VIS_MODES.
ns.VIS_MODES = {
	never = "Never", always = "Always", mouseover = "Mouseover (hovered frame)",
	in_combat = "In Combat", out_of_combat = "Out of Combat",
	in_raid = "In Raid Group", in_party = "In Party", solo = "Solo",
}
ns.VIS_MODE_ORDER = {"mouseover", "always", "never", "in_combat", "out_of_combat", "in_raid", "in_party", "solo"}

local function SimpleVerdict(mode, state)
	if mode == "never" then return false end
	if mode == "always" then return true end
	if mode == "in_combat" then return state.inCombat end
	if mode == "out_of_combat" then return not state.inCombat end
	if mode == "in_raid" then return state.inRaid end
	if mode == "in_party" then return state.inParty end
	if mode == "solo" then return not (state.inRaid or state.inParty) end
	return "mouseover"
end

local function Verdict(d)
	local EUI = EllesmereUI
	local state = {
		inCombat = InCombatLockdown() or UnitAffectingCombat("player") or false,
		inRaid = IsInRaid(),
		inParty = IsInGroup() and not IsInRaid(),
	}
	if not HasEUI() then return SimpleVerdict(d.visibility, state) end
	local ok, r = pcall(function()
		if EUI.EvalVisibilityExtended then
			if d.visibilityMatch ~= "any" and EUI.CheckVisibilityOptions
				and EUI.CheckVisibilityOptions(d) then return false end
			local r = EUI.EvalVisibilityExtended(d, "visibility", state, EUI.VIS_CAPS_DEFAULT)
			if r ~= nil then return r end
		end
		local mode = d.visibility or "always"
		if mode == "mouseover" then return "mouseover" end
		return EUI.CheckVisibilityMode(mode, state) and true or false
	end)
	if ok then return r end
	return d.visibility == "never" and false or "mouseover"
end
ns.Verdict = Verdict

local function ShouldShow(f, verdict)
	local d = ns.DB()
	if d.visibility == "never" then return false end
	if f == hoverFrame and (verdict == "mouseover" or d.hoverAlways) then return true end
	return verdict == true and f:IsVisible()
end

local wakeTimer, wakeAt
local UpdateIcons

local function ScheduleWake(at)
	if not at then return end
	if wakeAt and wakeAt <= at then return end
	if wakeTimer then wakeTimer:Cancel() end
	wakeAt = at
	wakeTimer = C_Timer.NewTimer(math.max(0.05, at - GetTime()), function()
		wakeTimer, wakeAt = nil, nil
		UpdateIcons()
	end)
end

local function UpdateIcon(f, condition)
	local o = icons[f]
	if not o then return end
	local u = Active() and f:GetAttribute("unit")
	local c = u and cache[u]
	local k = c and header:GetAttribute("k:" .. u)
	local e = c and k and c.list[k]
	if c and c.target and not (UnitInfo("target") and UnitCanAssist("player", "target")) then e = nil end
	if not e or not ShouldShow(f, condition) then
		o:Hide()
		return
	end
	local state, start, duration = BlessingState(u, e.track)
	ScheduleWake(ns.PaintIcon(o, f, e.icon, e.spell ~= nil, state, start, duration, ns.Owner(u, c, e, state)))
end

function UpdateIcons()
	local verdict = Verdict(ns.DB())
	for f in pairs(icons) do UpdateIcon(f, verdict) end
end
ns.UpdateIcons = UpdateIcons

-------------------------------------------------------------------------------
--  Who cast which blessing: tooltip lines on the hovered frame, and whether
--  the blessing on the pick icon is yours (its green border)
-------------------------------------------------------------------------------
local blessingByName    -- aura name -> blessing number (normal and greater)

local function BlessingNames()
	if blessingByName then return blessingByName end
	local t = {}
	for b = 1, 7 do
		local n, g = PP.Spells and PP.Spells[b], PP.GSpells and PP.GSpells[b]
		if type(n) == "string" and n ~= "" then t[n] = b end
		if type(g) == "string" and g ~= "" then t[g] = b end
	end
	if next(t) then blessingByName = t end
	return t
end

-- The paladin blessings on unit, in aura order: { b, name, icon, caster, mine }.
-- Second return: true when the client hides auras from addons (combat).
-- Kept per unit until its auras change (ForgetBlessings): every icon repaint
-- asks, and a raid repaints up to 40 icons at once.
local blessingsSeen = {}  -- unit -> { list, hidden }
local mineMemory = {}     -- "unit:b" -> true / false, the last answer seen (see MineOn)

local function ForgetBlessings(unit)
	if unit then blessingsSeen[unit] = nil return end
	wipe(blessingsSeen)
	wipe(mineMemory)
end

local function UnitBlessings(unit)
	local seen = blessingsSeen[unit]
	if seen then return seen[1], seen[2] end
	local out, hidden = {}, false
	local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
	if not get then return out, hidden end
	-- While auras are secret (combat, some instances) the client refuses addon
	-- reads with an error: don't ask. pcall too, for the moments it refuses anyway.
	if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then
		blessingsSeen[unit] = {out, true}
		return out, true
	end
	local names = BlessingNames()
	for i = 1, 40 do
		local ok, a = pcall(get, unit, i, "HELPFUL")
		if not ok then hidden = true break end
		if not a then break end
		local name = a.name
		if issecret(name) then
			hidden = true
		elseif name and names[name] then
			local src = a.sourceUnit
			local caster, mine
			if src and not issecret(src) then
				caster = UnitName(src)
				if issecret(caster) then caster = nil end
				mine = UnitIsUnit(src, "player") and true or false
			end
			out[#out + 1] = {b = names[name], name = name, icon = a.icon, caster = caster, mine = mine}
		end
	end
	blessingsSeen[unit] = {out, hidden}
	return out, hidden
end

-- Is blessing number b on unit one you cast? nil when the client hides auras
-- (combat): then the last answer seen for that player and blessing.
local function MineOn(unit, b)
	if not b or b == 0 then return false end
	local list, hidden = UnitBlessings(unit)
	local key = unit .. ":" .. b
	for _, e in ipairs(list) do
		if e.b == b and e.mine ~= nil then
			mineMemory[key] = e.mine
			return e.mine
		end
	end
	if hidden then return mineMemory[key] end
	mineMemory[key] = nil
	return false
end

-- Is the blessing on the pick icon yours to keep up? Your PallyPower assignment
-- for that player: an individual pick, or your class assignment.
local function YoursToCast(c, e)
	if not e.track or e.track == 0 then return false end
	local name, classID = Who(c)
	if not name then return false end
	local a = Assigned(name, classID)
	if a == 0 then a = ClassBlessing(classID) end
	return a == e.track
end

-- "mine" / "theirs" / "missing" / "none" / nil for the pick icon (see ns.PaintIcon).
function ns.Owner(unit, c, e, state)
	if not state then return nil end
	if state == "missing" then
		return YoursToCast(c, e) and "missing" or "none"
	end
	local mine = MineOn(unit, e.track)
	if mine == nil then return nil end
	if mine then return "mine" end
	return YoursToCast(c, e) and "theirs" or "none"
end

local function CasterColor(e)
	if e.mine then return 0.25, 1, 0.25 end
	local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS.PALADIN
	if c then return c.r, c.g, c.b end
	return 0.96, 0.55, 0.73
end

-- Tooltip lines: added to the frame's own unit tooltip, or a tooltip of our own
-- when the frame doesn't show one.
local tipFrame, tipOurs -- the frame whose tooltip has our lines; whether we opened it

local function AddTooltipLines(f)
	if ns.DB().casters ~= "tooltip" then return end
	if hoverFrame ~= f or not Active() then return end
	local u = f:GetAttribute("unit")
	if not u or not UnitExists(u) then return end
	local tip = GameTooltip
	if tipFrame == f and tip:IsShown() and tip:GetOwner() == f then return end
	local list, hidden = UnitBlessings(u)
	local theirs = tip:IsShown() and tip:GetOwner() == f
	if not theirs then
		tip:SetOwner(f, "ANCHOR_RIGHT")
		local name = GetUnitName(u, true)
		local r, g, b = 1, 1, 1
		local cls = UnitClassBase(u)
		local c = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
		if c then r, g, b = c.r, c.g, c.b end
		tip:SetText(name or u, r, g, b)
	end
	tip:AddLine("Blessings", 1, 0.82, 0)
	if #list == 0 then
		tip:AddLine(hidden and "Hidden in combat" or "None", 0.6, 0.6, 0.6)
	end
	for _, e in ipairs(list) do
		local left = e.icon and ("|T" .. e.icon .. ":14:14:0:0:64:64:5:59:5:59|t " .. e.name) or e.name
		local r, g, b = CasterColor(e)
		tip:AddDoubleLine(left, e.mine and "You" or (e.caster or "Unknown"), 1, 1, 1, r, g, b)
	end
	tip:Show()
	tipFrame, tipOurs = f, not theirs
end

-- A refreshed unit tooltip drops our lines: add them back.
local function HookTooltip()
	pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipCleared", function()
		tipFrame, tipOurs = nil, nil
		if hoverFrame then C_Timer.After(0, function() if hoverFrame then AddTooltipLines(hoverFrame) end end) end
	end)
end

-- Blessings on the hovered unit changed: rebuild our own tooltip (the frame's own one refreshes itself).
local function CastersChanged(unit)
	local f = hoverFrame
	if not f or f:GetAttribute("unit") ~= unit then return end
	if tipFrame == f and tipOurs then
		tipFrame = nil
		AddTooltipLines(f)
	end
end

local function OnFrameEnter(f)
	hoverFrame = f
	UpdateIcon(f, Verdict(ns.DB()))
	-- the frame's own tooltip usually appears in the same OnEnter: add to it a moment later
	C_Timer.After(0, function() AddTooltipLines(f) end)
end

local function OnFrameLeave(f)
	if hoverFrame == f then hoverFrame = nil end
	UpdateIcon(f, Verdict(ns.DB()))
	if tipFrame == f then
		if tipOurs and GameTooltip:GetOwner() == f then GameTooltip:Hide() end
		tipFrame, tipOurs = nil, nil
	end
end

-------------------------------------------------------------------------------
--  Building each unit's choices (out of combat only)
-------------------------------------------------------------------------------
local function UnitTokens()
	-- "player" always: the player frame lets you bless yourself solo, in party and in raid.
	-- "target" always too, with a list that suits anyone (see BuildChoices).
	local t = {"player", "target"}
	if IsInRaid() then
		for i = 1, MAX_RAID_MEMBERS do t[#t + 1] = "raid" .. i end
	else
		for i = 1, MAX_PARTY_MEMBERS do t[#t + 1] = "party" .. i end
	end
	return t
end

-- The target frame: secure code can't follow a retarget in combat, so its list
-- is every blessing you know (castable on anyone), starting at the target's pick.
local function BuildTargetChoices()
	local name, classID = UnitInfo("target")
	local list, k = {}, 1
	local want
	if name then
		want = previews[name]
		if want == nil then want = Assigned(name, classID) end
		if want == 0 then want = ClassBlessing(classID) end
	end
	for i = 1, 6 do
		if PP:CanBuff(PP.player, i) then
			local spell = PP:CanBuffBlessing(i, 0, "player")
			if spell then
				list[#list + 1] = {b = i, spell = spell, track = i, icon = PP.NormalBlessingIcons[i]}
				if i == want then k = #list end
			end
		end
	end
	if #list == 0 then return end
	return {target = true, list = list, k = k}
end

-- The cycle PallyPower's own player buttons use: 0 (the class blessing) then every
-- blessing this paladin knows and the player still needs. The current pick always stays in.
local function BuildChoices(unit)
	if unit == "target" then return BuildTargetChoices() end
	local name, classID = UnitInfo(unit)
	if not name then return end
	local assigned = Assigned(name, classID)
	local current = previews[name]
	if current == nil then current = assigned end
	local list, k = {}, 1

	local _, classBlessing = PP:GetSpellID(classID)
	local classSpell = classBlessing > 0 and PP:CanBuffBlessing(classBlessing, 0, unit) or nil
	list[1] = {
		b = 0, spell = classSpell, track = classBlessing,
		icon = classBlessing > 0 and PP.BlessingIcons[classBlessing] or nil,
	}

	local isSelf = (name == PP.player)
	local last = isSelf and 6 or 7 -- no Blessing of Sacrifice on yourself
	for i = 1, last do
		local keep = (i == current or i == assigned)
		if keep or (PP:CanBuff(PP.player, i) and PP:NeedsBuff(classID, i, name)) then
			local spell = PP:CanBuffBlessing(i, 0, unit)
			if spell or keep then
				list[#list + 1] = {b = i, spell = spell, track = i, icon = PP.NormalBlessingIcons[i]}
				if i == current then k = #list end
			end
		end
	end
	return {name = name, classID = classID, list = list, k = k}
end

local function ClearUnit(u)
	local n = applied[u]
	if not n then return end
	header:SetAttribute("n:" .. u, nil)
	header:SetAttribute("k:" .. u, nil)
	for k = 1, n do header:SetAttribute("s:" .. u .. ":" .. k, nil) end
	applied[u] = nil
end

-------------------------------------------------------------------------------
--  Finding the EllesmereUI and DaylightUI unit frames
-------------------------------------------------------------------------------
local HEADERS = {"ERFPartyHeader", "ERFFlatHeader"}
for g = 1, 8 do HEADERS[#HEADERS + 1] = "ERFGroupHeader" .. g end

local function Wrap(f)
	if wrapped[f] or not f or not f.IsProtected or not f:IsProtected() then return end
	if not f.RegisterForClicks or f:IsForbidden() then return end
	header:WrapScript(f, "OnEnter", ENTER)
	header:WrapScript(f, "OnLeave", LEAVE)
	f:HookScript("OnEnter", OnFrameEnter)
	f:HookScript("OnLeave", OnFrameLeave)
	icons[f] = ns.NewIcon(f)
	wrapped[f] = true
end

-- DaylightUI's player and target frames (kind "unit" also covers focus...) and its
-- party and raid tiles, through its public API.
local function ScanDaylight()
	local API = DUIAPI()
	if not (API and type(API.Frames) == "function") then return end
	for _, kind in ipairs({"unit", "party", "raid"}) do
		for f, unit in API.Frames(kind) do
			if kind ~= "unit" or unit == "player" or unit == "target" then
				Wrap(f)
				if wrapped[f] then duiFrames[f] = true end
			end
		end
	end
end

local function ScanFrames()
	ScanDaylight()
	-- EUI's own player frame, by name too, in case another addon owns ClickCastFrames
	Wrap(_G.EllesmereUIUnitFrames_Player)
	Wrap(_G.EllesmereUIUnitFrames_Target)
	for _, hname in ipairs(HEADERS) do
		local h = _G[hname]
		if h and h.GetChildren then
			for _, child in ipairs({h:GetChildren()}) do
				Wrap(child)
			end
		end
	end
	-- EUI lists its frames here while its own click-casting is off. A metatable
	-- means another click-cast addon owns the table: leave it to them.
	if type(ClickCastFrames) == "table" and not getmetatable(ClickCastFrames) then
		for f, on in pairs(ClickCastFrames) do
			if on and type(f) == "table" then Wrap(f) end
		end
	end
end

-------------------------------------------------------------------------------
--  The cast click on a frame (out of combat; the secure snippets do the same in combat)
-------------------------------------------------------------------------------
-- The setting's attribute names: "shift-3" -> "shift-type3", "shift-spell3".
local function CastAttributes()
	local mod, btn = tostring(ns.DB().castButton):match("^(%a*%-?)([1-5])$")
	if not btn then mod, btn = "", "3" end
	return mod .. "type" .. btn, mod .. "spell" .. btn
end

local function Disown(f)
	local ta, sa = f:GetAttribute("pp-ta"), f:GetAttribute("pp-sa")
	if ta then f:SetAttribute(ta, nil) end
	if sa then f:SetAttribute(sa, nil) end
	f:SetAttribute("pp-ta", nil)
	f:SetAttribute("pp-sa", nil)
end

local function Own(f, ta, sa, spell)
	if f:GetAttribute("pp-ta") ~= ta then Disown(f) end
	f:SetAttribute("pp-ta", ta)
	f:SetAttribute("pp-sa", sa)
	f:SetAttribute(ta, "spell")
	f:SetAttribute(sa, spell)
end

-------------------------------------------------------------------------------
--  Refresh
-------------------------------------------------------------------------------
local function SetBarHidden()
	local bar = _G.PallyPowerFrame
	if not bar or InCombatLockdown() then return end
	local d = ns.DB()
	bar:SetShown(not (d.enabled and d.hideBar))
end

local function Refresh()
	if not header then return end
	if InCombatLockdown() then dirty = true UpdateIcons() return end
	dirty = false
	refreshing = true

	local on = Active()
	header:SetAttribute("pp-on", on or nil)
	if on then
		ScanFrames()
		local seen = {}
		for _, u in ipairs(UnitTokens()) do
			local c = BuildChoices(u)
			if c then
				seen[u] = true
				local old = applied[u]
				header:SetAttribute("n:" .. u, #c.list)
				header:SetAttribute("k:" .. u, c.k)
				for k, e in ipairs(c.list) do
					header:SetAttribute("s:" .. u .. ":" .. k, e.spell)
				end
				for k = #c.list + 1, old or 0 do
					header:SetAttribute("s:" .. u .. ":" .. k, nil)
				end
				applied[u] = #c.list
				cache[u] = c
			end
		end
		for u in pairs(applied) do
			if not seen[u] then ClearUnit(u) cache[u] = nil end
		end
	else
		for u in pairs(applied) do ClearUnit(u) end
		wipe(cache)
		ClearOverrideBindings(header)
	end

	-- The cast click: set up on the frame being hovered right now; the enter
	-- snippet does it for every other frame. A frame that stops being ours, or
	-- still has the click from before the setting changed, loses it.
	local ta, sa = CastAttributes()
	header:SetAttribute("pp-ta", ta)
	header:SetAttribute("pp-sa", sa)
	header:SetAttribute("pp-wm", ns.DB().wheelMod)
	-- the hovered frame's wheel, re-bound with the current modifier
	ClearOverrideBindings(header)
	local hu = on and hoverFrame and hoverFrame:GetAttribute("unit")
	if hu and cache[hu] then
		local wm = ns.DB().wheelMod
		SetOverrideBindingClick(header, true, wm .. "MOUSEWHEELUP", WHEEL_BUTTON, "Up")
		SetOverrideBindingClick(header, true, wm .. "MOUSEWHEELDOWN", WHEEL_BUTTON, "Down")
	end
	for f in pairs(wrapped) do
		local u = f:GetAttribute("unit")
		local c = on and u and cache[u]
		if c and f == hoverFrame then
			Own(f, ta, sa, c.list[c.k] and c.list[c.k].spell)
		elseif not c or (f:GetAttribute("pp-ta") and f:GetAttribute("pp-ta") ~= ta) then
			Disown(f)
		end
	end

	refreshing = false
	SetBarHidden()
	UpdateIcons()
end

local queued = false
local function QueueRefresh()
	if queued then return end
	queued = true
	C_Timer.After(0.2, function()
		queued = false
		Refresh()
	end)
end
ns.Refresh = QueueRefresh

local iconsQueued = false
local function QueueIcons()
	if iconsQueued then return end
	iconsQueued = true
	C_Timer.After(0.15, function()
		iconsQueued = false
		UpdateIcons()
	end)
end

-------------------------------------------------------------------------------
--  A wheel step changed a unit's pick: a preview until you cast it.
-------------------------------------------------------------------------------
local function OnHeaderAttribute(_, name, value)
	if refreshing or type(name) ~= "string" then return end
	local u = name:match("^k:(.+)$")
	local c = u and cache[u]
	local e = c and value and c.list[value]
	if not e then return end
	c.k = value
	local who, classID = Who(c)
	if who then
		local b = c.target and AsAssignment(classID, e.b) or e.b
		previews[who] = (b ~= Assigned(who, classID)) and b or nil
	end
	UpdateIcons()
	-- You can show up twice (player frame + your party/raid frame): rebuild so both agree.
	-- In combat the other frame catches up when combat ends.
	if not InCombatLockdown() then QueueRefresh() end
end

-------------------------------------------------------------------------------
--  You cast a player's pick: it becomes your PallyPower assignment.
--  SENT names the target, SUCCEEDED (same cast GUID) says it went off.
-------------------------------------------------------------------------------
local castTargets = {}  -- cast GUID -> target name
local castReplaces = {} -- cast GUID -> {paladin, blessing name, target} whose blessing it overwrites

local function SpellName(id)
	if C_Spell and C_Spell.GetSpellName then return C_Spell.GetSpellName(id) end
	return GetSpellInfo and (GetSpellInfo(id))
end

-- Before the cast lands: does the target carry another paladin's copy of it?
-- Read now, since the aura is gone once ours replaces it.
local function OnCastSent(target, guid, spellID)
	castTargets[guid] = target
	castReplaces[guid] = nil
	if not ns.DB().tellReplaced then return end
	local b = BlessingNames()[SpellName(spellID) or ""]
	if not b then return end
	for _, u in ipairs(UnitTokens()) do
		if UnitExists(u) and SafeName(u) == target then
			for _, e in ipairs((UnitBlessings(u))) do
				if e.b == b and e.mine == false and e.caster and e.caster ~= SafeName("player") then
					castReplaces[guid] = {e.caster, e.name, target}
					return
				end
			end
			return
		end
	end
end

local function OnCastSucceeded(guid, spellID)
	local target = guid and castTargets[guid]
	if not target then return end
	castTargets[guid] = nil
	local r = castReplaces[guid]
	castReplaces[guid] = nil
	if r and ns.DB().tellReplaced then
		local who = Ambiguate and Ambiguate(r[1], "short") or r[1]
		local on = Ambiguate and Ambiguate(r[3], "short") or r[3]
		local msg = r[3] == r[1] and ("I replaced " .. who .. "'s " .. r[2] .. ".")
			or ("I replaced " .. who .. "'s " .. r[2] .. " on " .. on .. ".")
		pcall(SendChatMessage, msg, "SAY")
	end
	local b = BlessingNames()[SpellName(spellID) or ""]
	if not b then return end
	for u, c in pairs(cache) do
		local e = c.list[c.k]
		local who, classID = Who(c)
		if e and who and e.track == b and (who == target or SafeName(u) == target) then
			local want = c.target and AsAssignment(classID, e.b) or e.b
			previews[who] = nil
			if want ~= Assigned(who, classID) then Assign(who, classID, want) end
			UpdateIcons()
			return
		end
	end
end

-------------------------------------------------------------------------------
--  Setup
-------------------------------------------------------------------------------
local function Setup()
	if header then return end
	ns.DB()
	-- PallyPower failed to load properly (its error is already reported): stay out of the way
	if type(PP.UpdateLayout) ~= "function" or type(PP.CanBuff) ~= "function" then return end

	header = CreateFrame("Frame", "PallyPowerIntegrationHeader", UIParent, "SecureHandlerBaseTemplate")
	header:HookScript("OnAttributeChanged", OnHeaderAttribute)

	wheel = CreateFrame("Button", WHEEL_BUTTON, UIParent, "SecureActionButtonTemplate")
	wheel:RegisterForClicks("AnyDown", "AnyUp")
	header:WrapScript(wheel, "OnClick", WHEEL)
	HookTooltip()

	-- PallyPower rebuilds its layout whenever the roster, spells or assignments change.
	hooksecurefunc(PP, "UpdateLayout", QueueRefresh)
	hooksecurefunc(PP, "UpdateRoster", QueueRefresh)

	local ev = CreateFrame("Frame")
	ev:RegisterEvent("PLAYER_REGEN_ENABLED")
	ev:RegisterEvent("PLAYER_REGEN_DISABLED")
	ev:RegisterEvent("GROUP_ROSTER_UPDATE")
	ev:RegisterEvent("PLAYER_ENTERING_WORLD")
	ev:RegisterEvent("SPELLS_CHANGED")
	ev:RegisterEvent("UNIT_AURA")
	ev:RegisterEvent("PLAYER_TARGET_CHANGED")
	ev:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
	ev:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
	ev:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", "player")
	ev:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
	ev:SetScript("OnEvent", function(_, event, unit, a2, a3, a4)
		if event == "UNIT_SPELLCAST_SENT" then
			-- (unit, target, castGUID, spellID)
			if type(a2) == "string" and not issecret(a2) and a2 ~= "" and a3 then OnCastSent(a2, a3, a4) end
		elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
			OnCastSucceeded(a2, a3)
		elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
			if a2 then castTargets[a2] = nil castReplaces[a2] = nil end
		elseif event == "UNIT_AURA" then
			ForgetBlessings(unit)
			if unit and cache[unit] then QueueIcons() end
			if unit then CastersChanged(unit) end
		elseif event == "PLAYER_REGEN_ENABLED" then
			ForgetBlessings()  -- auras readable again
			if dirty then Refresh() else UpdateIcons() end
		elseif event == "PLAYER_REGEN_DISABLED" then
			UpdateIcons()
		elseif event == "PLAYER_TARGET_CHANGED" then
			ForgetBlessings()
			-- out of combat the target's list starts at its own pick; in combat the
			-- list stays (it suits anyone) and only the icon follows
			if InCombatLockdown() then UpdateIcons() else QueueRefresh() end
		else
			if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
				ForgetBlessings()  -- unit tokens may point at other players now
			end
			QueueRefresh()
		end
	end)
	-- target, zone, mount, resting and Party Mode edges for the visibility conditions
	if HasEUI() and EllesmereUI.RegisterVisibilityUpdater then
		EllesmereUI.RegisterVisibilityUpdater(QueueIcons)
	end
	-- DaylightUI makes its raid tiles as the group grows (some mid-fight): pick them
	-- up. FrameMade also replays every frame made so far.
	local API = DUIAPI()
	if API and type(API.On) == "function" then
		API.On("FrameMade", function(kind, _, _, isPreview)
			if not isPreview and (kind == "unit" or kind == "party" or kind == "raid") then QueueRefresh() end
		end, ADDON)
	end
	QueueRefresh()
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	ns.DB() -- takes the old folder's settings, if it's here
	-- The old folder is running this session too: turn it off for next time and
	-- stay out of its way until then, so the two never both hook the frames.
	if oldLoaded then
		if C_AddOns and C_AddOns.DisableAddOn then C_AddOns.DisableAddOn(OLD_ADDON) end
		print("|cffF58CBAPallyPower Integration|r: the old PallyPower_EllesmereUI folder is turned off and your settings were copied. Type /reload to finish, then you can delete that folder.")
		return
	end
	Setup()
end)
