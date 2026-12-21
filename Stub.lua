----------------------------------------------------------------------
-- VoidSequencer 2.0: a stub. The rotation key moved into VoidBars (the VoidBars merge, 2026-12-20: "combining = one real
-- addon"). This addon runs no rotation; it only keeps VoidSequencer's per-character saved data (VoidSequencerDB,
-- VoidSequencerCharDB) loadable. VoidBars lists it in OptionalDeps, so it loads first and VoidBars takes that data over
-- while VoidBars loads (VoidBars\Parts.lua), once per character. VoidBars stands its copy down only for versions before 2.
----------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    local VB = _G.VoidBars
    if not (VB and VB.PART_MOVED and VB.PART_MOVED.rotation) then
        print("|cff00c7ffVoidSequencer|r: the rotation key is part of |cff00c7ffVoidBars|r now (2.0 or newer). Install, update or turn on VoidBars to get it back; your settings wait here until then.")
    end
end)
