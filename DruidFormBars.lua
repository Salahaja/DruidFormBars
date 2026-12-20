-- Druid Form Bars
--
--  * Action Bars 2-8 can each show a different set of 12 slots in Cat, Bear
--    and Moonkin Form (Options > AddOns > Druid Form Bars, or /formbars).
--  * Preview shows a form's bars while you stay out of form, so you can drag
--    abilities onto them.
--  * Keeps the main bar on the form page after an in-place reshift
--    (/cast !Cat Form while in Cat), which Blizzard's bars get wrong on Forever.
--  * Keeps a macro, "AutoReshift", that reshifts whatever form you are in (Cat
--    from caster form). It runs through an addon button so the bars know which
--    form is being reshifted and can hold it through the reshift. Any macro
--    with the #DruidFormBars line is kept up to date the same way.
--
-- Everything that touches Blizzard's action bars runs inside secure handlers,
-- the system bar addons use for paging, so it also works in combat.

local _, playerClass = UnitClass("player")
if playerClass ~= "DRUID" then
	return
end

-------------------------------------------------------------------------------
-- Static data
-------------------------------------------------------------------------------

local FORM_KINDS = { "cat", "bear", "moonkin" } -- forms that can switch bars
local FORM_LABEL = { cat = "Cat", bear = "Bear", moonkin = "Moonkin" }

-- Blizzard's usual main bar page for each form. Only used by Preview until the
-- addon has seen the real page for that form on this character.
local DEFAULT_MAIN_PAGE = { cat = 7, bear = 9, moonkin = 10 }

-- Bars that can switch by form, with their Edit Mode names and normal page.
local BARS = {
	{ frame = "MultiBarBottomLeft", label = "Action Bar 2", page = 6 },
	{ frame = "MultiBarBottomRight", label = "Action Bar 3", page = 5 },
	{ frame = "MultiBarRight", label = "Action Bar 4", page = 3 },
	{ frame = "MultiBarLeft", label = "Action Bar 5", page = 4 },
	{ frame = "MultiBar5", label = "Action Bar 6", page = 13 },
	{ frame = "MultiBar6", label = "Action Bar 7", page = 14 },
	{ frame = "MultiBar7", label = "Action Bar 8", page = 15 },
}

-- Slot sets a bar can borrow. Page N holds action slots (N-1)*12+1 to N*12.
-- Pages 11 and 8 belong to no bar. Page 11 is only used for possession and
-- skyriding, which Forever's content barely has; page 8 is Tree of Life's bar
-- (and Prowl's in other versions), but Prowl doesn't use it on Forever (tested
-- 2026-12-20). Page 12 is left out: the game keeps slots 133-144 for totems.
local TREE_OF_LIFE = 33891
local SOURCES = {
	{ page = 11, label = "Hidden page 11 (121-132)" },
	{ page = 8, label = "Hidden page 8 (85-96)" },
	{ page = 2, label = "Bar 1 page 2 (13-24)" },
	{ page = 6, label = "Bar 2 slots (61-72)", owner = "MultiBarBottomLeft" },
	{ page = 5, label = "Bar 3 slots (49-60)", owner = "MultiBarBottomRight" },
	{ page = 3, label = "Bar 4 slots (25-36)", owner = "MultiBarRight" },
	{ page = 4, label = "Bar 5 slots (37-48)", owner = "MultiBarLeft" },
	{ page = 13, label = "Bar 6 slots (145-156)", owner = "MultiBar5" },
	{ page = 14, label = "Bar 7 slots (157-168)", owner = "MultiBar6" },
	{ page = 15, label = "Bar 8 slots (169-180)", owner = "MultiBar7" },
}
local SOURCE_BY_PAGE = {}
for _, source in ipairs(SOURCES) do
	SOURCE_BY_PAGE[source.page] = source
end

local MACRO_NAME = "AutoReshift"
local MACRO_MARKER = "#DruidFormBars" -- marks the macro as this addon's; # lines do nothing in a macro
local RESHIFT_BUTTON = "DruidFormBarsReshift"
local HOLD_CHECKS = 12 -- how many bar checks a reshift waits to land (about 2 seconds at most)

local DB -- DruidFormBarsDB, per character

local function DefaultSettings()
	return {
		pages = { MultiBarBottomLeft = { cat = 11, bear = 8, moonkin = 15 } },
		autoReshift = true,
		mainPages = {},
	}
end

local function Print(msg)
	print("|cff33ff99Druid Form Bars:|r " .. msg)
end

-------------------------------------------------------------------------------
-- Form detection: by spell ID, with English names as a fallback
-------------------------------------------------------------------------------

local FORM_BY_SPELL = {
	[768] = "cat",
	[5487] = "bear",
	[9634] = "bear",
	[24858] = "moonkin",
	[783] = "travel",
	[1066] = "aquatic",
}

local FORM_BY_NAME = {
	["Cat Form"] = "cat",
	["Bear Form"] = "bear",
	["Dire Bear Form"] = "bear",
	["Moonkin Form"] = "moonkin",
	["Travel Form"] = "travel",
	["Aquatic Form"] = "aquatic",
}

local function SpellName(spellID)
	if C_Spell and C_Spell.GetSpellName then
		return C_Spell.GetSpellName(spellID)
	elseif GetSpellInfo then
		return (GetSpellInfo(spellID))
	end
end

-- The forms this addon handles, with their stance bar index ([form:N]).
-- Flight forms and anything unknown are left out on purpose, so AutoReshift
-- never shifts you out of a flight form in mid-air.
local function ScanForms()
	local forms = {}
	for index = 1, GetNumShapeshiftForms() do
		local _, _, _, spellID = GetShapeshiftFormInfo(index)
		local name = spellID and SpellName(spellID)
		local kind = spellID and (FORM_BY_SPELL[spellID] or (name and FORM_BY_NAME[name]))
		if kind and name then
			forms[#forms + 1] = { index = index, kind = kind, name = name, spellID = spellID }
		end
	end
	return forms
end

-- "[form:1] bear; [form:3] cat; ...; [form] other; none"
local function BuildFormKinds(forms)
	local clauses = {}
	for _, form in ipairs(forms) do
		clauses[#clauses + 1] = ("[form:%d] %s"):format(form.index, form.kind)
	end
	clauses[#clauses + 1] = "[form] other"
	clauses[#clauses + 1] = "none"
	return table.concat(clauses, "; ")
end

local function CatName(forms)
	for _, form in ipairs(forms) do
		if form.kind == "cat" then
			return form.name
		end
	end
end

-- What the AutoReshift button casts: the form you're in again, or Cat from caster.
local function BuildCastText(forms, withBang)
	local bang = withBang and "!" or ""
	local clauses = {}
	for _, form in ipairs(forms) do
		clauses[#clauses + 1] = ("[form:%d] %s%s"):format(form.index, bang, form.name)
	end
	local cat = CatName(forms)
	if cat then
		clauses[#clauses + 1] = ("[noform] %s%s"):format(bang, cat)
	end
	if #clauses == 0 then
		return nil
	end
	return table.concat(clauses, "; ")
end

local function BuildMacroBody(forms)
	local tooltip = BuildCastText(forms, false)
	if not tooltip then
		return nil
	end
	local body = ("#showtooltip %s\n%s\n/click %s"):format(tooltip, MACRO_MARKER, RESHIFT_BUTTON)
	if #body > 255 then
		body = ("#showtooltip\n%s\n/click %s"):format(MACRO_MARKER, RESHIFT_BUTTON)
	end
	return body
end

-------------------------------------------------------------------------------
-- Secure handler (runs in combat)
-------------------------------------------------------------------------------

local handler = CreateFrame("Frame", "DruidFormBarsHandler", UIParent, "SecureHandlerStateTemplate")

-- The state driver re-sets "state-formbars" whenever it differs from the
-- current value. Clearing it at the top makes the driver set it again on its
-- next check (right after a form or bar change, and at least every 0.2s), so
-- this runs as a steady check. That's what catches the reshift: the game never
-- reports a form change for it, so nothing else would tell us to fix the bars.
handler:SetAttribute("_onstate-formbars", [=[
	if not newstate then
		return
	end
	self:SetAttribute("state-formbars", nil)
	if newstate == "skip" then
		return
	end

	local reported = newstate
	local kind = newstate

	-- Learn each form's main bar page while the game reports the form properly.
	if (kind == "cat" or kind == "bear" or kind == "moonkin") and HasBonusActionBar() and not IsStealthed() then
		self:SetAttribute("mainpage-" .. kind, GetBonusBarIndex())
	end

	-- Reshift hold, set by the AutoReshift button just before it casts.
	-- "holdarmed" counts down while we wait for the reshift to land; once the
	-- game reports no form, the hold is active until it reports a form again.
	local hold = self:GetAttribute("hold")
	if hold then
		local armed = self:GetAttribute("holdarmed")
		local stop = false
		if kind == "none" then
			if armed and armed <= 0 then
				stop = true -- the reshift never landed; this is a real exit
			else
				self:SetAttribute("holdarmed", nil)
				kind = hold
			end
		elseif kind == hold then
			if armed then
				self:SetAttribute("holdarmed", armed - 1)
			else
				stop = true -- the game shows the form again
			end
		else
			stop = true -- changed to another form
		end
		if stop then
			self:SetAttribute("hold", nil)
			self:SetAttribute("holdarmed", nil)
		end
	end

	-- Preview from the settings window (never in combat).
	local preview = self:GetAttribute("preview")
	if preview and not PlayerInCombat() then
		kind = preview
	end

	-- Bars 2-8: set each button's page for this form (nil = the bar's own slots).
	for b = 1, (self:GetAttribute("numbars") or 0) do
		local want = self:GetAttribute("p-" .. b .. "-" .. kind)
		if self:GetAttribute("cur-" .. b) ~= want then
			self:SetAttribute("cur-" .. b, want)
			for i = 1, 12 do
				self:GetFrameRef("b" .. b .. "-" .. i):SetAttribute("actionpage", want)
			end
		end
	end

	-- Main bar: Blizzard's rule, plus the form's page when the game reports the
	-- form without its bar, or when holding/previewing a form.
	if not (HasVehicleActionBar() or HasOverrideActionBar() or HasTempShapeshiftActionBar()) then
		local page = GetActionBarPage()
		local want = page
		if page == 1 then
			if kind ~= reported then
				want = self:GetAttribute("mainpage-" .. kind) or (kind == preview and self:GetAttribute("defpage-" .. kind)) or 1
			elseif HasBonusActionBar() then
				want = GetBonusBarIndex()
			else
				want = self:GetAttribute("mainpage-" .. kind) or 1
			end
		end
		local main = self:GetFrameRef("main")
		if main:GetAttribute("actionpage") ~= want then
			main:SetAttribute("actionpage", want)
			-- Blizzard's buttons only redraw when one of their own attributes changes.
			local n = (self:GetAttribute("refreshes") or 0) + 1
			self:SetAttribute("refreshes", n)
			for i = 1, 12 do
				self:GetFrameRef("main" .. i):SetAttribute("formbars-refresh", n)
			end
		end
	end
]=])

-- The button AutoReshift clicks. Before it casts, it tells the handler which
-- form is being reshifted. If an earlier reshift left the game showing no form,
-- it reshifts the held form instead of falling back to Cat.
-- It casts the form spell directly ("!Cat Form", the same call /cast makes)
-- rather than running macro text, because a macro started from inside your
-- macro can be dropped by the game. It has no parent and no size, so it is
-- never drawn but stays clickable even with the UI hidden.
local reshiftButton = CreateFrame("Button", RESHIFT_BUTTON, nil, "SecureActionButtonTemplate")
reshiftButton:RegisterForClicks("AnyUp", "AnyDown")
reshiftButton:SetAttribute("type", "spell")
reshiftButton:SetAttribute("useOnKeyDown", false) -- /click sends a key-up click; only that one casts
local reshiftPresses = 0 -- every click that reached the button, for /formbars status
reshiftButton:HookScript("PostClick", function(_, _, down)
	if not down then
		reshiftPresses = reshiftPresses + 1
	end
end)
SecureHandlerWrapScript(reshiftButton, "OnClick", handler, [=[
	if down then
		return
	end
	owner:SetAttribute("clicks", (owner:GetAttribute("clicks") or 0) + 1)
	local kind = SecureCmdOptionParse(owner:GetAttribute("formkinds") or "")
	local spell = SecureCmdOptionParse(owner:GetAttribute("castspells") or "")
	local hold = owner:GetAttribute("hold")
	if kind == "cat" or kind == "bear" or kind == "moonkin" then
		owner:SetAttribute("hold", kind)
		owner:SetAttribute("holdarmed", owner:GetAttribute("holdchecks"))
		if HasBonusActionBar() and not IsStealthed() then
			owner:SetAttribute("mainpage-" .. kind, GetBonusBarIndex())
		end
	elseif kind == "none" and hold and owner:GetAttribute("name-" .. hold) then
		spell = "!" .. owner:GetAttribute("name-" .. hold)
	end
	self:SetAttribute("spell", spell)
	owner:SetAttribute("lastspell", spell or "nothing")
]=])

-- Instant catch: runs the moment Blizzard changes the main bar's page. During a
-- reshift hold (or a preview), Blizzard dropping the bar to page 1 is undone
-- before the bar is ever drawn on the caster page, so it doesn't even blink.
local MAIN_BAR_CATCH = [=[
	if name ~= "actionpage" or value ~= 1 then
		return
	end
	local kind = owner:GetAttribute("hold")
	local preview = owner:GetAttribute("preview")
	if preview and not PlayerInCombat() then
		kind = preview
	end
	if not kind or GetActionBarPage() ~= 1
		or HasVehicleActionBar() or HasOverrideActionBar() or HasTempShapeshiftActionBar() then
		return
	end
	local want = owner:GetAttribute("mainpage-" .. kind) or (kind == preview and owner:GetAttribute("defpage-" .. kind))
	if want and want ~= value then
		self:SetAttribute("actionpage", want)
	end
]=]

-------------------------------------------------------------------------------
-- Pushing settings into the handler (out of combat only)
-------------------------------------------------------------------------------

local events = CreateFrame("Frame")
local wiredBars = {} -- [index] = BARS entry, for bars whose buttons were found
local kindSpell = {} -- kind -> form spell ID, for the out-of-combat hold check
local wired, lastDriver, macrosReady, lastMacroBody, warnedMacroName, warnedMacroFail, pendingApply

local function WireHandler()
	if not (MainActionBar and _G.ActionButton12) then
		Print("couldn't find Blizzard's main action bar; is a bar addon replacing it?")
		return false
	end
	handler:SetFrameRef("main", MainActionBar)
	for i = 1, 12 do
		handler:SetFrameRef("main" .. i, _G["ActionButton" .. i])
	end
	SecureHandlerWrapScript(MainActionBar, "OnAttributeChanged", handler, MAIN_BAR_CATCH)
	for _, bar in ipairs(BARS) do
		if _G[bar.frame] and _G[bar.frame .. "Button12"] then
			local b = #wiredBars + 1
			wiredBars[b] = bar
			for i = 1, 12 do
				handler:SetFrameRef(("b%d-%d"):format(b, i), _G[bar.frame .. "Button" .. i])
			end
		end
	end
	handler:SetAttribute("numbars", #wiredBars)
	handler:SetAttribute("holdchecks", HOLD_CHECKS)
	for kind, page in pairs(DEFAULT_MAIN_PAGE) do
		handler:SetAttribute("defpage-" .. kind, page)
	end
	for kind, page in pairs(DB.mainPages) do
		handler:SetAttribute("mainpage-" .. kind, page)
	end
	return true
end

local function ApplyPages()
	if InCombatLockdown() then
		pendingApply = true
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		return false
	end
	pendingApply = nil
	for b, bar in ipairs(wiredBars) do
		local pages = DB.pages[bar.frame]
		for _, kind in ipairs(FORM_KINDS) do
			local page = pages and pages[kind]
			if page == bar.page then
				page = nil
			end
			handler:SetAttribute(("p-%d-%s"):format(b, kind), page)
		end
	end
	return true
end

-- Every macro tagged with MACRO_MARKER is this addon's, whatever it's called and
-- whichever tab it's on (you may have renamed it, or made your own from the old
-- text), so all of them get the current text. Name, icon and bar slot stay.
local function MarkedMacros()
	local found = {}
	local numAccount, numCharacter = GetNumMacros()
	local consts = Constants and Constants.MacroConsts
	local characterBase = (consts and consts.MAX_ACCOUNT_MACROS) or MAX_ACCOUNT_MACROS or 120
	local function Check(index)
		local name, _, body = GetMacroInfo(index)
		if body and body:find(MACRO_MARKER, 1, true) then
			found[#found + 1] = { index = index, name = name, body = body, character = index > characterBase }
		end
	end
	for i = 1, numAccount or 0 do
		Check(i)
	end
	for i = characterBase + 1, characterBase + (numCharacter or 0) do
		Check(i)
	end
	return found
end

local function TryCreateMacro(body, perCharacter)
	for _, icon in ipairs({ "INV_MISC_QUESTIONMARK", 134400 }) do
		local ok, index = pcall(CreateMacro, MACRO_NAME, icon, body, perCharacter)
		if ok and index and index > 0 then
			return true
		end
	end
	return GetMacroIndexByName(MACRO_NAME) > 0
end

local function UpdateMacro(forms)
	if not DB.autoReshift then
		return
	end
	local body = BuildMacroBody(forms)
	if not body or body == lastMacroBody then
		return
	end

	local marked = MarkedMacros()
	if #marked > 0 then
		lastMacroBody = body
		for _, macro in ipairs(marked) do
			if macro.body ~= body then
				EditMacro(macro.index, nil, nil, body)
				if not macro.body:find("/click " .. RESHIFT_BUTTON, 1, true) then
					Print(("updated your %s macro. It now tells the bars which form you're reshifting, so they stay put."):format(macro.name))
				end
			end
		end
		return
	end

	if GetMacroIndexByName(MACRO_NAME) > 0 then
		if not warnedMacroName then
			warnedMacroName = true
			Print(("you already have a macro named %s, so I left it alone. Rename it to get the auto-updating one."):format(MACRO_NAME))
		end
		return
	end

	local where
	if TryCreateMacro(body, true) then
		where = "under this character's macros"
	elseif TryCreateMacro(body, false) then
		where = "under General macros"
	end
	if where then
		lastMacroBody = body
		Print(("made the %s macro. Open /macro, find it %s, and drag it to your bar in place of any other reshift macro."):format(MACRO_NAME, where))
	elseif not warnedMacroFail then
		-- Not marking the body as done, so the next refresh tries again.
		warnedMacroFail = true
		Print(("couldn't make the %s macro yet; your macro slots may be full. Make any macro whose text is:\n%s"):format(MACRO_NAME, (body:gsub("\n", " | "))))
	end
end

local function Refresh()
	if not DB then
		return
	end
	if InCombatLockdown() then
		events:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end

	if not wired then
		wired = WireHandler()
		if not wired then
			return
		end
		ApplyPages()
	end
	if pendingApply then
		ApplyPages()
	end

	local forms = ScanForms()
	wipe(kindSpell)
	for _, form in ipairs(forms) do
		kindSpell[form.kind] = kindSpell[form.kind] or form.spellID
		handler:SetAttribute("name-" .. form.kind, form.name)
	end
	local formKinds = BuildFormKinds(forms)
	handler:SetAttribute("formkinds", formKinds)
	handler:SetAttribute("castspells", BuildCastText(forms, true) or "")

	local driver = "[petbattle][vehicleui][overridebar][possessbar] skip; " .. formKinds
	if driver ~= lastDriver then
		lastDriver = driver
		RegisterStateDriver(handler, "formbars", driver)
	end

	if macrosReady then
		UpdateMacro(forms)
	end
end

-- An active hold ends on its own when the game reports a form again. Out of
-- combat we can also check your buffs, so a real exit from the held form never
-- leaves its bars up.
local function CheckHold()
	if InCombatLockdown() or not handler:GetAttribute("hold") or handler:GetAttribute("holdarmed") then
		return
	end
	local spellID = kindSpell[handler:GetAttribute("hold")]
	if spellID and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID and not C_UnitAuras.GetPlayerAuraBySpellID(spellID) then
		handler:SetAttribute("hold", nil)
	end
end

-------------------------------------------------------------------------------
-- Preview
-------------------------------------------------------------------------------

local previewBar

local function SetPreview(kind)
	if kind and InCombatLockdown() then
		Print("can't preview in combat.")
		return
	end
	if not InCombatLockdown() then
		handler:SetAttribute("preview", kind)
	end
	if previewBar then
		previewBar:Update(kind)
	end
end

local function CreatePreviewBar()
	local f = CreateFrame("Frame", "DruidFormBarsPreviewBar", UIParent)
	f:SetSize(420, 58)
	f:SetPoint("TOP", 0, -120)
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:Hide()

	local bg = f:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.8)

	f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.text:SetPoint("TOP", 0, -8)

	local x = -150
	for _, kind in ipairs(FORM_KINDS) do
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(90, 22)
		b:SetPoint("BOTTOM", x, 8)
		b:SetText(FORM_LABEL[kind])
		b:SetScript("OnClick", function()
			SetPreview(kind)
		end)
		x = x + 100
	end
	local done = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	done:SetSize(90, 22)
	done:SetPoint("BOTTOM", x, 8)
	done:SetText("Done")
	done:SetScript("OnClick", function()
		SetPreview(nil)
	end)

	function f:Update(kind)
		if kind then
			self.text:SetText(("Previewing %s bars. Drag abilities onto your bars."):format(FORM_LABEL[kind]))
			self:Show()
		else
			self:Hide()
		end
	end
	return f
end

-------------------------------------------------------------------------------
-- Settings window (Options > AddOns > Druid Form Bars)
-------------------------------------------------------------------------------

local panel, category

local function GetPage(barFrame, kind)
	return DB.pages[barFrame] and DB.pages[barFrame][kind]
end

local function SetPage(barFrame, kind, page)
	DB.pages[barFrame] = DB.pages[barFrame] or {}
	DB.pages[barFrame][kind] = page
	if not ApplyPages() then
		Print("you're in combat; the change will apply when combat ends.")
	end
	if panel and panel.UpdateWarnings then
		panel:UpdateWarnings()
	end
end

-- Page 8 is only in the game's way if your main bar ever pages to it.
local function PageEightTaken()
	for index = 1, GetNumShapeshiftForms() do
		local _, _, _, spellID = GetShapeshiftFormInfo(index)
		if spellID == TREE_OF_LIFE then
			return true
		end
	end
	for _, page in pairs(DB.mainPages) do
		if page == 8 then
			return true
		end
	end
	return false
end

local function GetWarnings()
	local lines = {}
	for _, kind in ipairs(FORM_KINDS) do
		local usedBy = {}
		for _, bar in ipairs(BARS) do
			local page = GetPage(bar.frame, kind)
			local source = page and SOURCE_BY_PAGE[page]
			if source then
				if usedBy[page] then
					lines[#lines + 1] = ("%s: %s and %s both use %s."):format(FORM_LABEL[kind], usedBy[page], bar.label, source.label)
				else
					usedBy[page] = bar.label
				end
				local ownerFrame = source.owner and _G[source.owner]
				if source.owner ~= bar.frame and ownerFrame and ownerFrame:IsShown() then
					lines[#lines + 1] = ("%s: %s uses %s, but that bar is turned on, so both show the same abilities."):format(FORM_LABEL[kind], bar.label, source.label)
				end
				if page == 2 then
					lines[#lines + 1] = ("%s: %s uses Bar 1 page 2. Only do that if you never page your main bar."):format(FORM_LABEL[kind], bar.label)
				elseif page == 8 and PageEightTaken() then
					lines[#lines + 1] = ("%s: %s uses page 8, but your main bar uses page 8 in Tree of Life, so these abilities show there too."):format(FORM_LABEL[kind], bar.label)
				end
			end
		end
	end
	return lines
end

local function CreatePanel()
	local p = CreateFrame("Frame")
	p:Hide()

	local title = p:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Druid Form Bars")

	local intro = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	intro:SetWidth(600)
	intro:SetJustifyH("LEFT")
	intro:SetText("Each bar can show its own 12 slots in Cat, Bear and Moonkin Form, taken from a hidden page or borrowed from a bar you don't use. Pick a set for each, then use Preview (or shift into the form) and drag abilities onto the bar.")

	local COLS = { 150, 310, 470 }
	local ROW_TOP, ROW_STEP = -100, -34

	for c, kind in ipairs(FORM_KINDS) do
		local header = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
		header:SetPoint("TOPLEFT", COLS[c] + 4, ROW_TOP + 18)
		header:SetText(FORM_LABEL[kind])
	end

	for r, bar in ipairs(BARS) do
		local y = ROW_TOP + (r - 1) * ROW_STEP
		local label = p:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
		label:SetPoint("TOPLEFT", 16, y - 6)
		label:SetText(bar.label)

		for c, kind in ipairs(FORM_KINDS) do
			local dropdown = CreateFrame("DropdownButton", nil, p, "WowStyle1DropdownTemplate")
			dropdown:SetPoint("TOPLEFT", COLS[c], y)
			dropdown:SetWidth(150)
			dropdown:SetupMenu(function(_, root)
				root:CreateRadio("Normal", function()
					return GetPage(bar.frame, kind) == nil
				end, function()
					SetPage(bar.frame, kind, nil)
				end)
				for _, source in ipairs(SOURCES) do
					if source.page ~= bar.page then
						root:CreateRadio(source.label, function()
							return GetPage(bar.frame, kind) == source.page
						end, function()
							SetPage(bar.frame, kind, source.page)
						end)
					end
				end
			end)
		end
	end

	local warnTop = ROW_TOP + #BARS * ROW_STEP - 6
	local warnings = p:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	warnings:SetPoint("TOPLEFT", 16, warnTop)
	warnings:SetWidth(600)
	warnings:SetJustifyH("LEFT")
	warnings:SetTextColor(1, 0.5, 0.25)

	local previewLabel = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	previewLabel:SetPoint("TOPLEFT", 16, warnTop - 70)
	previewLabel:SetText("Preview")

	local x = 16
	for _, kind in ipairs(FORM_KINDS) do
		local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
		b:SetSize(110, 22)
		b:SetPoint("TOPLEFT", x, warnTop - 90)
		b:SetText(FORM_LABEL[kind] .. " bars")
		b:SetScript("OnClick", function()
			SetPreview(kind)
		end)
		x = x + 120
	end
	local stop = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	stop:SetSize(110, 22)
	stop:SetPoint("TOPLEFT", x, warnTop - 90)
	stop:SetText("Stop preview")
	stop:SetScript("OnClick", function()
		SetPreview(nil)
	end)

	local previewHint = p:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	previewHint:SetPoint("TOPLEFT", 16, warnTop - 118)
	previewHint:SetWidth(600)
	previewHint:SetJustifyH("LEFT")
	previewHint:SetText("Close this window after starting a preview. It stays on until you click Done or Stop preview, type /formbars off, or enter combat.")

	local check = CreateFrame("CheckButton", nil, p, "UICheckButtonTemplate")
	check:SetPoint("TOPLEFT", 12, warnTop - 146)
	local checkText = check.Text or check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	if not check.Text then
		checkText:SetPoint("LEFT", check, "RIGHT", 4, 0)
	end
	checkText:SetText("Keep the AutoReshift macro up to date")
	check:SetScript("OnClick", function(self)
		DB.autoReshift = self:GetChecked() and true or false
		if DB.autoReshift then
			lastMacroBody = nil
			Refresh()
		end
	end)

	function p:UpdateWarnings()
		local lines = GetWarnings()
		warnings:SetText(#lines > 0 and table.concat(lines, "\n") or "")
	end

	p:SetScript("OnShow", function()
		check:SetChecked(DB.autoReshift)
		p:UpdateWarnings()
	end)
	return p
end

local function RegisterPanel()
	if not (Settings and Settings.RegisterCanvasLayoutCategory) then
		return
	end
	panel = CreatePanel()
	category = Settings.RegisterCanvasLayoutCategory(panel, "Druid Form Bars")
	Settings.RegisterAddOnCategory(category)
end

local function OpenPanel()
	if category then
		Settings.OpenToCategory(category:GetID())
	else
		Print("the settings window isn't available on this client.")
	end
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------

events:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 ~= "DruidFormBars" then
			return
		end
		events:UnregisterEvent("ADDON_LOADED")
		DruidFormBarsDB = DruidFormBarsDB or DefaultSettings()
		DB = DruidFormBarsDB
		DB.pages = DB.pages or {}
		DB.mainPages = DB.mainPages or {}
		-- A set this version doesn't offer (page 12, offered by a test build of
		-- 1.3.0 before it turned out to be totem-only) goes back to Normal.
		for _, bar in ipairs(BARS) do
			local saved = DB.pages[bar.frame]
			for _, kind in ipairs(FORM_KINDS) do
				local page = saved and saved[kind]
				if page and not SOURCE_BY_PAGE[page] then
					saved[kind] = nil
					Print(("%s in %s Form was set to page %d, which %s, so it's back to Normal."):format(bar.label, FORM_LABEL[kind], page,
						page == 12 and "the game keeps for totems" or "isn't offered any more"))
				end
			end
		end
		if DB.autoReshift == nil then
			DB.autoReshift = true
		end
		previewBar = CreatePreviewBar()
		RegisterPanel()
		return
	elseif event == "PLAYER_LOGOUT" then
		if DB then
			for _, kind in ipairs(FORM_KINDS) do
				DB.mainPages[kind] = handler:GetAttribute("mainpage-" .. kind) or DB.mainPages[kind]
			end
		end
		return
	elseif event == "UNIT_AURA" then
		if arg1 == "player" and handler:GetAttribute("hold") then
			C_Timer.After(0.5, CheckHold)
		end
		return
	elseif event == "PLAYER_REGEN_DISABLED" then
		SetPreview(nil) -- fires just before combat lockdown starts
		return
	elseif event == "PLAYER_REGEN_ENABLED" then
		events:UnregisterEvent("PLAYER_REGEN_ENABLED")
		CheckHold()
	elseif event == "UPDATE_MACROS" then
		macrosReady = true
	elseif event == "PLAYER_ENTERING_WORLD" then
		events:UnregisterEvent("PLAYER_ENTERING_WORLD")
		-- Fallback in case UPDATE_MACROS never fires: assume macros have loaded by now.
		C_Timer.After(5, function()
			macrosReady = true
			Refresh()
		end)
	end
	Refresh()
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterEvent("UPDATE_MACROS")
events:RegisterEvent("UPDATE_SHAPESHIFT_FORMS")
events:RegisterUnitEvent("UNIT_AURA", "player")

-------------------------------------------------------------------------------
-- Slash command
-------------------------------------------------------------------------------

local function PrintStatus()
	local index = GetShapeshiftForm()
	local formName = "none"
	if index and index > 0 then
		local _, _, _, spellID = GetShapeshiftFormInfo(index)
		formName = (spellID and SpellName(spellID)) or ("form " .. index)
	end
	Print(("game reports: form %d (%s), form bar %s (offset %d), page %d"):format(
		index or 0, formName, HasBonusActionBar() and "yes" or "no", GetBonusBarOffset() or 0, GetActionBarPage() or 0))
	Print(("main bar shows page %s; hold: %s%s; preview: %s"):format(
		tostring(MainActionBar and MainActionBar:GetAttribute("actionpage")),
		tostring(handler:GetAttribute("hold")),
		handler:GetAttribute("holdarmed") and " (waiting)" or "",
		tostring(handler:GetAttribute("preview"))))
	for _, form in ipairs(ScanForms()) do
		Print(("[form:%d] %s"):format(form.index, form.name))
	end
	local blocked = false
	for _, method in ipairs({ "HasAccessConstraints", "HasAnyForbiddenAspects", "IsForbidden" }) do
		local ok, result = pcall(function() return reshiftButton[method] and reshiftButton[method](reshiftButton) end)
		blocked = blocked or (ok and result and true or false)
	end
	Print(("reshift button: reached %d times, handled %d times, last cast %s%s"):format(reshiftPresses,
		handler:GetAttribute("clicks") or 0, tostring(handler:GetAttribute("lastspell") or "none yet"),
		blocked and " - the game has BLOCKED this button" or ""))
	local marked = MarkedMacros()
	if #marked == 0 then
		Print("reshift macro: none found. Turn on the AutoReshift option in /formbars to make one.")
	end
	for _, macro in ipairs(marked) do
		local ready = macro.body:find("/click " .. RESHIFT_BUTTON, 1, true)
		Print(("reshift macro: %s (%s) - %s"):format(macro.name, macro.character and "character" or "General",
			ready and "ready" or "old text, will update out of combat"))
	end
end

SLASH_DRUIDFORMBARS1 = "/formbars"
SlashCmdList.DRUIDFORMBARS = function(msg)
	msg = strlower(strtrim(msg or ""))
	if msg == "" then
		OpenPanel()
	elseif msg == "status" then
		PrintStatus()
	elseif msg == "off" or msg == "stop" then
		SetPreview(nil)
	elseif FORM_LABEL[msg] then
		SetPreview(msg)
	else
		Print("/formbars opens settings; /formbars cat, bear or moonkin previews; /formbars off stops; /formbars status shows what the game reports.")
	end
end
