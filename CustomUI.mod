<?xml version="1.0" encoding="UTF-8"?>
<ModuleFile xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
    <UiMod name="CustomUI" version="1.4.29" date="2026-12-21">
        <Author name="Talladego" email="" />
        <Description text="Modular Return of Reckoning UI replacement with built-in settings window (/cui), component toggles, and shared systems." />
        <VersionSettings gameVersion="1.4.8" windowsVersion="1.0" savedVariablesVersion="1.0" />
        <Dependencies>
            <!-- Common core: shared utility helpers used throughout the default UI code. -->
            <Dependency name="EASystem_Utils" />
            <!-- Common core: generic window helper functions and show/hide toggles. -->
            <Dependency name="EASystem_WindowUtils" />
            <!-- Common core: default frame/title/button templates used by CustomUI windows. -->
            <Dependency name="EATemplate_DefaultWindowSkin" />
            <!-- Settings window: stock User Settings templates / patterns. -->
            <Dependency name="EA_SettingsWindow" />
            <Dependency name="EASystem_ActionBarClusterManager" optional="true" />
            <Dependency name="EASystem_AdvancedWindowManager" optional="true" />
            <Dependency name="EA_Window_Help" optional="true" />
            <!-- PlayerStatusWindow component: status bar/unit frame templates used by the copied player frame. -->
            <Dependency name="EATemplate_UnitFrames" />
            <!-- PlayerStatusWindow component: legacy template assets still referenced by the stock copy. -->
            <Dependency name="EA_LegacyTemplates" />
            <!-- PlayerStatusWindow component: tooltip helpers used by mouseover handlers. -->
            <Dependency name="EASystem_Tooltips" />
            <!-- PlayerStatusWindow component: layout editor registration for moving/saving the window position. -->
            <Dependency name="EASystem_LayoutEditor" />
            <!-- PlayerStatusWindow component: references player tactic/career context used by stock logic. -->
            <Dependency name="EA_TacticsWindow" />
            <!-- PlayerStatusWindow component: ensures stock player status resources are loaded so this component can reuse default assets. -->
            <Dependency name="EA_PlayerStatusWindow" />
            <!-- Influence badge context menu (Current Area / manual live events). -->
            <Dependency name="EA_ContextMenu" optional="true" />
            <!-- Influence badge: event reward NPC claim snapshots (SelectEventRewards hook). -->
            <Dependency name="EA_InteractionWindow" optional="true" />
            <!-- Optional: stock PQ tracker exposes GetLocalAreaInfluenceID; badge works via GetAreaData if absent. -->
            <Dependency name="EA_ObjectiveTrackers" optional="true" />
            <!-- GroupWindow component: ensures stock group window assets are loaded so member rows render correctly. -->
            <Dependency name="EA_GroupWindow" />
            <!-- TargetWindow component: overrides target window hooks and layout. -->
            <Dependency name="EA_TargetWindow" />
            <!-- TargetWindow component: relies on TargetInfo batch logic from stock targetinfo. -->
            <Dependency name="EASystem_TargetInfo" />
            <!-- Common optional: slash command registration for /customui and /cui control commands. -->
            <Dependency name="LibSlash" optional="true" />
            <!-- Optional: frametime hitch breadcrumbs (/libperf CustomUI …). -->
            <Dependency name="LibPerf" optional="true" />
            <Dependency name="EA_CareerResourcesWindow" />
            <!-- SCT component: ensures stock easystem_eventtext loads first so our overrides apply last. -->
            <Dependency name="EASystem_EventText" />
            <!-- KillTracker: Combat TextLog listen + LayoutEditor feed. -->
            <Dependency name="EA_ChatWindow" />
            <!-- GroupIcons: career icon IDs via Icons.* -->
            <Dependency name="EATemplate_Icons" />
            <!-- GroupIcons scenario top damage/heal badges: scoreboard atlas EA_ScenarioSummary01_d8. -->
            <Dependency name="EA_ScenarioSummaryWindow" />
            <!-- QoL RedAlert vignette texture -->
            <Dependency name="EA_ScreenFlashWindow" />
            <!-- QoL AltTracker: backpack money frame + inventory events -->
            <Dependency name="EA_BackpackWindow" />
            <Dependency name="EASystem_ResourceFrames" />
            <!-- MacroWindow: stock macros UI + SetMacroData / GetMacrosData -->
            <Dependency name="EA_MacroWindow" />
            <!-- MacroWindow Delete confirm dialog -->
            <Dependency name="EASystem_DialogManager" optional="true" />
            <!-- TargetWindow renown badge: GraphQL character.renownRank via libquery_worker -->
            <Dependency name="LibQuery" optional="true" />
            <!-- TargetWindow boss aggro: NPC_AGGRO channel-9 JSON (same feed as AggroMeter) -->
            <Dependency name="ror_PacketHandling" optional="true" />
            <Dependency name="json" optional="true" />
        </Dependencies>
        <Files>
            <File name="Source/CustomUI.lua" />
            <!-- Shared: loaded before any component that depends on them -->
            <File name="Source/Shared/Shared.xml" />
            <File name="Source/Shared/Archetypes.lua" />
            <File name="Source/Shared/BuffTracker/BuffTrackerLayout.lua" />
            <File name="Source/Shared/BuffTracker/BuffTrackerGrouping.lua" />
            <File name="Source/Shared/BuffTracker/BuffTrackerRules.lua" />
            <File name="Source/Shared/BuffTracker/BuffTracker.lua" />
            <File name="Source/Shared/BuffTracker/BuffGroups.lua" />
            <File name="Source/Shared/BuffTracker/BuffLists.lua" />
            <File name="Source/Shared/BuffTracker/BuffFilterDefaults.lua" />
            <File name="Source/Shared/TargetPresence.lua" />
            <File name="Source/Shared/TargetRenownLookup.lua" />
            <File name="Source/Shared/PortraitCareerBadge.lua" />
            <File name="Source/Shared/PortraitInfluenceTrack.lua" />
            <File name="Source/Shared/ProgressSessionStats.lua" />
            <File name="Source/Shared/StockProgressBars.lua" />
            <File name="Source/Shared/UnitFrame/TargetFrame.lua" />
            <File name="Source/Components/PlayerStatusWindow/Controller/PlayerStatusWindowController.lua" />
            <File name="Source/Components/PlayerStatusWindow/View/PlayerStatusWindow.xml" />
            <File name="Source/Components/TargetWindow/Controller/TargetWindowController.lua" />
            <File name="Source/Components/TargetWindow/View/TargetWindow.xml" />
            <File name="Source/Components/PlayerStatusWindow/Controller/PlayerPetWindowController.lua" />
            <File name="Source/Components/PlayerStatusWindow/View/PlayerPetWindow.xml" />
            <File name="Source/Components/TargetHUD/Controller/TargetHUDAggro.lua" />
            <File name="Source/Components/TargetHUD/Controller/TargetHUDController.lua" />
            <File name="Source/Components/TargetHUD/View/TargetHUD.xml" />
            <File name="Source/Components/TargetHUD/View/TargetAggroAlert.xml" />
            <File name="Source/Components/GroupWindow/Controller/GroupWindowController.lua" />
            <File name="Source/Components/GroupWindow/View/GroupWindow.xml" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesEvents.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesArchetypes.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesSort.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesRoster.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesScenario.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesWarband.lua" />
            <File name="Source/Components/UnitFrames/Controller/UnitFramesController.lua" />
            <File name="Source/Components/UnitFrames/View/UnitFrames.xml" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsSpatialProbe.lua" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsWarbandLeaders.lua" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsOutsiderTracker.lua" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsRoster.lua" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsScenarioStats.lua" />
            <File name="Source/Components/GroupIcons/Controller/GroupIconsController.lua" />
            <File name="Source/Components/GroupIcons/View/GroupIcons.xml" />
            <!-- SmartAssist (scenario + party/warband /assist macro) -->
            <File name="Source/Components/SmartAssist/View/SmartAssistIcons.xml" />
            <File name="Source/Components/SmartAssist/Controller/SmartAssistGroupStats.lua" />
            <File name="Source/Components/SmartAssist/Controller/SmartAssistController.lua" />
            <!-- SCT component (v2 load order) -->
            <File name="Source/Components/SCT/Controller/SCTSettings.lua" />
            <File name="Source/Components/SCT/Controller/SCTAbilityIconCache.lua" />
            <File name="Source/Components/SCT/View/CustomUI_EventTextLabel.xml" />
            <File name="Source/Components/SCT/View/CustomUI_SCTAbilityNameSuffix.xml" />
            <File name="Source/Components/SCT/View/SCTAbilityIcon.xml" />
            <File name="Source/Components/SCT/Controller/SCTAnim.lua" />
            <File name="Source/Components/SCT/Controller/SCTOverrides.lua" />
            <File name="Source/Components/SCT/Controller/SCTAbilityIconResolver.lua" />
            <File name="Source/Components/SCT/Controller/SCTEventEntry.lua" />
            <File name="Source/Components/SCT/Controller/SCTEventTracker.lua" />
            <File name="Source/Components/SCT/Controller/SCTCombatSync.lua" />
            <File name="Source/Components/SCT/Controller/SCTHandlers.lua" />
            <File name="Source/Components/SCT/Controller/SCTCombatChat.lua" />
            <File name="Source/Components/SCT/Controller/SCTController.lua" />
            <File name="Source/Components/SCT/View/SCT.xml" />
            <!-- KillTracker component -->
            <File name="Source/Components/KillTracker/Controller/KillTrackerParser.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerSession.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerFormat.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerChat.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerCapture.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerWindow.lua" />
            <File name="Source/Components/KillTracker/Controller/KillTrackerController.lua" />
            <File name="Source/Components/KillTracker/View/KillTracker.xml" />
            <!-- QoL component -->
            <File name="Source/Components/QoL/Controller/QoLAltTrackerData.lua" />
            <File name="Source/Components/QoL/Controller/QoLAltTrackerTooltips.lua" />
            <File name="Source/Components/QoL/Controller/QoLAltTracker.lua" />
            <File name="Source/Components/QoL/View/QoLAltTracker.xml" />
            <File name="Source/Components/QoL/View/QoLAltTrackerGoldPanel.xml" />
            <File name="Source/Components/QoL/Controller/QoLRezzAccept.lua" />
            <File name="Source/Components/QoL/Controller/QoLAutoSellTrash.lua" />
            <File name="Source/Components/QoL/Controller/QoLBattleFatigueHeal.lua" />
            <File name="Source/Components/QoL/Controller/QoLTravel.lua" />
            <File name="Source/Components/QoL/Controller/QoLZoneQuests.lua" />
            <File name="Source/Components/QoL/Controller/QoLRedAlert.lua" />
            <File name="Source/Components/QoL/Controller/QoLAutoSurrender.lua" />
            <File name="Source/Components/QoL/Controller/QoLActionButtons.lua" />
            <File name="Source/Components/QoL/Controller/QoLButtonClickSound.lua" />
            <File name="Source/Components/QoL/Controller/QoLAutoPotion.lua" />
            <File name="Source/Components/QoL/Controller/QoLController.lua" />
            <File name="Source/Components/QoL/View/QoLTravel.xml" />
            <File name="Source/Components/QoL/View/QoLRedAlert.xml" />
            <File name="Source/Components/QoL/View/QoLAutoPotionAlert.xml" />
            <File name="Source/Components/QoL/View/QoLDriver.xml" />
            <!-- MacroWindow component -->
            <File name="Source/Components/MacroWindow/Controller/MacroWindowController.lua" />
            <File name="Source/Components/MacroWindow/View/MacroWindow.xml" />
            <!-- Settings window (merged; was CustomUISettingsWindow addon) -->
            <File name="Source/SettingsWindow/CustomUISettingsWindowTemplates.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabPlayer.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabTarget.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabTargetHUD.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabGroup.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabUnitFrames.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabGroupIcons.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabSCT.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabKillTracker.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabQoL.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabSmartAssist.xml" />
            <File name="Source/SettingsWindow/CustomUISettingsWindowTabbed.xml" />
        </Files>
        <OnInitialize>
            <!-- Component root windows: instantiated in Source/CustomUI.lua (EnsureRootWindowInstances) -->
            <CallFunction name="CustomUI.Initialize" />
            <CreateWindow name="CustomUISettingsWindowTabbed" show="false" />
        </OnInitialize>
        <OnShutdown>
            <CallFunction name="CustomUI.Shutdown" />
        </OnShutdown>
        <SavedVariables>
            <SavedVariable name="CustomUI.Settings" />
            <SavedVariable name="CustomUI_AltTrackerDB" global="true" />
        </SavedVariables>
    </UiMod>
</ModuleFile>