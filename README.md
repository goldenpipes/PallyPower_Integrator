# PallyPower Integration

WoW Forever addon that lets a paladin pick and cast PallyPower blessings straight from EllesmereUI or DaylightUI unit frames.

Hover your player, target, party or raid frame, then:

- **Mouse wheel** picks the blessing for that player. The pick is a preview until you cast it. Then it becomes your PallyPower individual assignment and syncs to the other paladins.
- **Middle-click** casts it. You can change the cast click (mouse button 4 or 5, or Shift, Ctrl or Alt with a click) and require a modifier while scrolling.

An icon on the hovered frame shows the current pick and how long your blessing has left. Its border tells you where things stand:

- **Green:** your blessing is on them.
- **Yellow:** yours has 30 seconds or less left.
- **Red:** yours is missing.
- **Greyed icon:** isn't yours to keep up. If it's on them, the countdown and swipe still show.

Hovering a frame also adds every paladin blessing on that player to the tooltip, with who cast it.

This works in combat. If raid slots shuffle mid-fight, the choices catch up when combat ends. On the target frame the wheel steps through every blessing you know, so it works on whoever you target, even in combat. Its icon mirrors the player frame's position.

## Requirements

- [PallyPower](https://github.com/AznamirWoW/PallyPower) (Forever version)
- One of:
  - EllesmereUI with its Unit Frames and/or Raid Frames modules
  - DaylightUI with its Unit Frames module

## Updating from 1.2.0 or earlier

The addon's folder is now `PallyPower_Integration` (it was `PallyPower_EllesmereUI`) and the command is `/ppi` (it was `/ppe`). If both folders are installed, the first login copies your settings across and turns the old addon off; type `/reload`, then delete the `PallyPower_EllesmereUI` folder. If the old folder is already gone, the settings start from the defaults.

## Settings

`/ppi` opens the settings:

- **With EllesmereUI:** the plugin's page in the EllesmereUI options panel (sidebar section **PallyPower**), with a live preview built from your EUI player frame.
- **With DaylightUI only:** the **PallyPower** plugin section of DaylightUI's options window (under Plugins).

The settings are:

- **Unit frames:** turn unit-frame blessings on or off, and hide PallyPower's own bar.
- **Bindings:** the click that casts (middle-click, mouse button 4 or 5, or Shift, Ctrl or Alt with a left, right or middle click), and a modifier to hold while scrolling (none, Shift, Ctrl or Alt).
- **Visibility:**
  - With EllesmereUI, its own visibility checklist: Never, Always or Mouseover (the hovered frame only), plus conditions such as in combat, in a raid or party, in a dungeon or instance, mounted, resting or with a target. Each condition has a Show and a Hide box, matched all together or any one.
  - With DaylightUI, one condition: Mouseover, Always, Never, in or out of combat, in a raid, in a party, or solo.
  - Either way, you can choose to always show the icon on the hovered frame.
- **Position:** over the portrait, inside or outside the frame, with X/Y offset and size.
- **Style:** border size and color, and the colors for your blessing (green), running out (yellow, with how many seconds counts), and missing (red). Each can be turned off, as can greying out blessings that aren't yours.
- **Cooldown:** a swipe and timer for your blessing's remaining time on that player. The swipe looks like your unit frames' own buffs. You can turn it off, show the timer only under a number of minutes, and set the text size, position, color and offset.
- **Blessing casters:** the tooltip lines, or off. When your cast replaces another paladin's copy of that blessing, the addon says so in /say ("I replaced Aldric's Blessing of Kings on Torahoof."); you can turn that off.

The settings are shared, so switching between EllesmereUI and DaylightUI keeps them.

`/ppi assign` (or `/pp blessings`) opens PallyPower's blessing assignment window. With EllesmereUI, EUI skins that window. You can turn the skin off under Blizzard Skins+ > Window Skins > Third-Party Addons.

## Notes

- EllesmereUI's or DaylightUI's own click-casting, or Clique, can conflict with this addon if they use the same click. Pick a different cast click or scroll modifier under Bindings if they do.
- You can't cast Blessing of Sacrifice on yourself, so it never appears in your own list.
