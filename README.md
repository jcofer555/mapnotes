# mapnotes

By **jcofer555**

An Ashita v4 addon for HorizonXI that lets you pin your own notes to zone maps. It also keeps NM kill times, spawn windows and placeholder repop timers.

Each note is a pin on the zone's map. A note's text stays hidden until you click its pin, so the map stays clean. You can drag pins around, show or hide notes one at a time or all at once, and browse the map of any zone, not just the one you're in.

## What it does

- **Full map** of any zone, with your notes as pins, you, your party and the enemies, NPCs and players near you. It can open in place of the game's map.
- **Minimap** that stays on screen and follows you.
- **Ready-made notes** from the HorizonXI wiki: EXP camps, cure burn, BST burn and BST solo camps, coffer spots and clamming points.
- **A walking line** from you to any note, along paths you can really walk.
- **Path recorder** that saves the way you walked, with the NPCs and doors to use, as a note.
- **NM timers** for 253 notorious monsters: kill times, spawn windows and placeholder repops.
- **Party locations**, with a ping that makes your party easy to spot.
- **Xbox controller** support on the full map.

![The full map of Valkurm Dunes with EXP camp pins, your position and an open camp note](images/full-map.png)

## Installation

1. Copy the `mapnotes` folder into your game's `addons` folder, so you have:
   ```
   HorizonXI\Game\addons\mapnotes\mapnotes.lua
   HorizonXI\Game\addons\mapnotes\mapbounds.lua
   HorizonXI\Game\addons\mapnotes\guides.lua
   HorizonXI\Game\addons\mapnotes\mapink.lua
   HorizonXI\Game\addons\mapnotes\nmdata.lua
   HorizonXI\Game\addons\mapnotes\winsnap.lua
   HorizonXI\Game\addons\mapnotes\maps\*.jpg
   HorizonXI\Game\addons\mapnotes\nav\*.nav
   ```
2. In game, run `/addon load mapnotes`. To load it every time, add that line to your Ashita startup script.

## Using the map

Open the map in any of these ways:

- Type `/mn map`.
- Type the game's `/map` command. While "Use this map instead of the game map" is on, mapnotes opens its own map instead of the game's.
- Open the game's map (for example **Map** in the game's main menu). mapnotes opens its own map and closes the game's map right away by pressing cancel for you (Escape, then B on the controller if that didn't do it), so you get this map instead. The game's main menu it was opened from comes back a second or two later; mapnotes waits for it (up to 4 seconds) and closes it the same way. Untick **Close the game's map when it opens** in the manager to keep both open side by side; then mapnotes' map closes again when the game's map closes.
  - While your main job is Beastmaster (not subjob), **Map** in the game's menu leaves the game's own map open and doesn't open mapnotes' map, so you can use the game's Widescan. `/map` and `/mn map` still open mapnotes' map. Turn it off with **Beastmaster: keep the game's map for Widescan** in the manager, which only shows on that job. mapnotes doesn't scan or show scan results itself.
- Press a key you've bound with Ashita, for example `/bind F10 /mn map`.

In the map window:

| Action | What it does |
| --- | --- |
| Click a pin | Show or hide that note's text |
| Hover a pin | Show the note's text as a tooltip |
| Drag a pin | Move the note (your own notes only) |
| Right-click a pin | Menu: **Edit note**, **Show/Hide text**, **Draw line to here** / **Clear line** or **Remove note**. Pins of a recorded path also have **Delete whole path** |
| Click a note's text | Edit the note |
| Double-click an empty spot on the map | Add a note there |
| **Add note** button | Add a note near the middle of the map |
| **Manager** button | Open or close the notes manager, the same as typing `/mapnotes` or `/mn`. On the minimap it's **Notes manager** at the bottom of the **Dots** menu |
| **Show all notes** / **Hide all notes** | Show or hide the text of every note in the zone. Recorded paths are left alone |
| **Path notes** | Shows only in zones with paths you saved with Record path. Shows or hides those paths' notes (start pins and marks) in this zone. Their dots are under **Recorded paths** in the map's options |
| Zone dropdown | Switch to any zone that has a map or notes. Type in the search box to filter the list |
| Notes dropdown | Jump to a note. It switches to the note's floor, scrolls to it, highlights it and shows its text |
| Arrow buttons | Flip between floors in zones with more than one map |
| Drag the window's edge or corner | With **Window fits map** on (the default), make the map bigger or smaller; the window snaps snugly around it when you let go. With it off, resize the window and the map keeps its size |
| **Map size** slider, or the **mouse wheel** over the map | Set how big the map is, from 25% to 400% (100% is 512 pixels). The wheel keeps the spot under the mouse in place. A map bigger than the screen scrolls |
| **Fit to screen** (or **Fit to window** when Window fits map is off) | Make the map as big as the screen allows, or as big as the window is now |
| **Window fits map** | The map window wraps around the map and grows or shrinks with it |
| Grid letters and numbers | When you zoom in and scroll away from the map's top or left edge, or zoom out so far that the printed letters get tiny, the grid letters (A-O) stay in a strip along the top of the map area and the numbers (1-15) down the left, lined up with the squares. `/mn rulers` turns this off |
| Typing in the game's chat line | Map Notes windows step aside so the chat shows, and come back when you finish typing (`/mn typing` turns this off) |
| **100%** | Put the map back to its normal size |
| **Escape** | Each press closes one window: the note editor first, then the map, the search window, the party list and the NM timers. |
| Checkboxes under the map buttons | Each kind of pin or dot has a colored checkbox. The pin kinds (**Your notes**, each wiki set such as **EXP camps**, **Coffer spots** or **Clamming points**, and **Recorded paths** for the dots of paths you recorded) are shown or hidden **per zone**: untick one and it hides on that zone's map only. The notes manager (`/mn`) sets them for all zones at once. The dots (**Enemies**, **NPCs**, **Players**, **Party**, **Alliance**), **Line to target** and **Grid above me** apply in every zone. The minimap has its own set of these in its **Dots** menu |
| **Style** next to Grid above me | Pick the grid square's text color, text size, height above your arrow, a dark edge around the letters and a dark box behind it. **Reset** puts it back to gold, size 14 |

### Xbox controller on the full map

While the full map is open, **LT** and **RT** flip to the previous / next map of the zone in zones with more than one map (turn it off with the **Controller** checkbox or `/mn pad`). The triggers don't reach the game while the full map is open; every other button and both sticks stay with the game as usual.

**B** closes the full map (the note editor first, if one is open). With the full map closed, B goes to the game. Turn it off with **Xbox controller: B closes the full map** in the manager.

Your own pins are red when the note is hidden and blue when it's shown. Wiki pins have a color per set: EXP camps green, cure burn camps cyan, BST burn camps purple, BST solo camps pink, coffer spots orange and clamming points brown. They keep their color and get a white ring when the note is open. Wiki pins can't be dragged, so they stay where the wiki puts them. Any pin turns gold for a few seconds after you pick it. A legend under the map buttons shows which is which.

## Minimap

A small map that can stay open all the time. It's on by default and shows the zone you're in, centered on you, on the floor you're on. It follows you as you move and switches zones with you.

![The minimap with the walking line to a camp, enemies in red and EXP camps in green](images/minimap.png)

| Control | What it does |
| --- | --- |
| **Full** button (or double-click the minimap) | Switch to the full map window. The minimap hides while the full map is open |
| **Mini** button in the full map | Close the full map and go back to the minimap |
| **Game map** button (minimap and full map) | Only while your main job is Beastmaster. Opens the game's own map, where Widescan is under Markers. mapnotes' maps step aside while it's open, and the minimap comes back when you close it |
| **-** / **+**, or the **mouse wheel** over the minimap | See more of the map, or look closer |
| **Shift** + drag the minimap | Move it, the same way infoexporter's Bags window moves: hold Shift and drag it anywhere (once a drag has started you can let go of Shift). It snaps to other windows and the screen edges as you drag. Without Shift it stays pinned to its spot, so it can't be moved by accident, and the new spot is saved when you let go of the mouse. Its spot, size and zoom are remembered for each character separately, so every character can keep its minimap in a different place |
| **Lock** button (padlock, next to **Dots**) | Locked (closed padlock, the default): the minimap keeps the size you set and its edges can't be dragged. Click it to unlock (open padlock), drag an edge or corner to resize, then click it again to lock |
| Hover / click a pin | Show the note's text / open that note on the full map |
| **Ping** button | Flash where your party and alliance are for a few seconds (only members whose dots are turned on in the minimap's Dots menu) |
| **Dots** button | Choose what shows: enemies, NPCs, players, party, alliance, recorded paths, your notes, the wiki sets, the line to your target, and your grid square above your arrow. **Notes manager** is at the bottom |
| **x** button | Turn the minimap off. `/mn mini` turns it back on |

The zone name and your grid square (like `J-6`) sit on their own line under the buttons and shrink to fit however narrow the minimap is. The minimap hides itself where there is no map: inside your Mog House, in cloisters and other small areas with no map picture. It comes back when you leave.

It shows the same kinds of pins, your arrow, dots and the line to a selected note as the full map. Its **Dots** menu is its own: what you turn on or off there only changes the minimap, and the checkboxes under the full map's buttons only change the full map. The minimap also stays up while you type in the chat line. Closing the full map any other way (its close box, Escape, B, or closing the game's map) also brings the minimap back. Escape never closes the minimap.

## You and your party on the map

On the map of the zone you're in, the same marker as the game's map shows where you are: a teal teardrop pin with a light edge, its point showing the way you're facing. It glides smoothly as you move, and with **Grid above me** on (the default) your grid square, like `J-6`, floats above it.

Around you, dots show what the game has loaded nearby, like the game's own map: **enemies** in red, **NPCs** in green and **other players** in blue, as small dots in the same colors as the game's map (dead enemies and doors are left out). With **Line to target** on (the default; a checkbox under the full map's buttons and in the minimap's Dots menu, set separately for each, or `/mn tline`), a yellow dashed line also shows the way to walk from you to your target, following walkable paths like the line to a note. Whatever you target gets the game map's target mark (four short blue bars around its dot, like a + with the middle open) on both maps, even if that kind of dot is turned off, and your own marker fades while it shows so the target stands out. How much it fades is the **Me while targeting** slider (100% = no fade, 0% = hidden; default 35%) in the manager under **Show where I am on the map** and in the grid **Style** popup, or `/mn fade <0-100>`. Hover a dot for its name. Each kind has its own checkbox under the map buttons and in the minimap's **Dots** menu. When you open the map for your own zone, it opens on the floor you're on and scrolls to you.

| Control | What it does |
| --- | --- |
| **Find me** | Switch to your floor and scroll the map to you |
| **Follow me** | Keep the map on your floor and centered on you as you move. If you flip to another map it stays there until you change floors or press **Find me** |
| **Party** checkbox | Show party members (on by default): small blue dots for players, green for Trusts, like the game's map |
| **Alliance** checkbox | Show alliance members as small blue dots (off by default) |
| **Ping party on open** checkbox | On by default: when the full map opens, rings spread out from your party and alliance dots for a few seconds so they're easy to spot. Members whose dots are turned off don't ping. The minimap never pings on its own; use its **Ping** button. `/mn ping` turns it on or off |
| **Party locations** | Open a list of everyone in your party and alliance: their zone, map grid square (like `H-8`), X/Y/Z position, map floor, and how far they are from you. Click a name to open that zone's map at their spot and make their marker flash for a few seconds (it shows even if their Party or Alliance dots are turned off) |

Under the buttons, the map shows your own coordinates as they change: your grid square, X, Y and Z, and which map you're on in zones with several. Hover over a dot or the arrow to see the name. Party and alliance members show anywhere in your zone. Nearby members come from the characters loaded on your screen; for those farther away, mapnotes asks the server where they are every 2 seconds while the full map, the minimap or the party list is showing, the same request the game's own map sends. Far-away positions refresh every 2 seconds instead of every frame. Nearby enemies, NPCs and players move every frame, and dots appear and disappear within a tenth of a second. Type `/mn far` to turn the request off, which limits dots to nearby members. Members in other zones aren't shown on your zone's map.

## Notes from the wiki

The first time version 2.8 or later loads, mapnotes adds two sets of ready-made notes next to your own. It never changes or removes your own notes.

- **EXP camps** (green pins): every camp on the [HorizonXI wiki's EXP Camps page](https://horizonffxi.wiki/EXP_Camps), with the level range, mobs and tips. Each camp's pin sits on the grid square the wiki gives, on the right map for zones with several. Squares typed as plain text on the wiki are used too. The few camps with no square at all sit in a row along the map's top-left corner.
- **Cure burn camps** (cyan pins): the Undead Burn Camps from the same EXP Camps page (WHM cure burn and holy parties).
- **BST burn camps** (purple pins): from [Xlight's BST Burn Guide](https://horizonffxi.wiki/Xlight%27s_BST_Burn_Guide) and the BST Burn Party Locations in the [Beastmaster Leveling Guide](https://horizonffxi.wiki/Beastmaster_Leveling_Guide), with level range, mobs, pets and party setup. Camps the wiki gives no grid square for sit along the top-left corner of the zone's map.
- **BST solo camps** (pink pins): the Solo Levels/Camps in the Beastmaster Leveling Guide and the charm camps table in the [BST Subjob Solo Leveling Guide](https://horizonffxi.wiki/BST_Subjob_Solo_Leveling_Guide), with pets, prey and drops.
- **Clamming points** (brown pins): the 8 Clamming Points in Bibiki Bay, from LandSandBoat's NPC data. The wiki says they don't move, but mapnotes watches them anyway: when you're near one and it isn't where the note says, the pin moves to the new spot. Hovering a pin shows when it was last seen and when it last moved.
- **Coffer spots** (orange pins): every spot where a treasure coffer can appear in the 18 coffer key zones, with which key opens it and which mobs drop the key (from the wiki's coffer key pages). Only one of a zone's spots has the coffer at a time. The spots come from LandSandBoat's coffer data, which HorizonXI is built on. In zones with several maps, mapnotes picks each coffer spot's floor by checking which map has rooms drawn at that spot (from `mapink.lua`), and confirms it with the game the first time you're in that zone.

**Line to a note:** opening a note (clicking its pin, or picking it from the notes dropdown, Search or the manager) selects it, and a dashed line (white dashes with a dark border) runs from your arrow to it. Under your coordinates the map shows **Line to:** with the note's name, the distance in yalms and, in zones with several maps, which map it's on. If you and the note are on different maps of the zone (another floor), the end that isn't on the map you're looking at is drawn as a hollow ring labeled with its real map (for example `note (map 2)` or `you (map 1)`), placed where it would be on this map. Switch to that map with the arrows to see the other end. Click **Clear line**, or close the note, to remove the line. The line follows walkable paths, the way you'd walk, using walk graphs made from the server's navmeshes (`nav` folder, 142 zones), and the **Line to:** row shows the walking distance. Where the route goes to another map of the zone (stairs, a drop or a ramp to another floor), a ring marks the spot with `to map N`, and the other map shows `from map N` where it comes in. Zones without a walk graph get a straight line. Type `/mn route` to switch to straight lines. The line only shows when you're in the note's zone.

Hover over a pin to read the note, or click it to keep it open. To find one, click **Search** in the map window (or **Search notes** in the manager, or type `/mn search [text]`). Pick **Everything**, **My notes** or one of the wiki sets, type part of a note or a zone name (for example `crab`, `Garlaige` or `30-`), and tick **Only** to stay in one zone. Click a result to open its map with that note showing. Each result has **Edit** (opens the editor) and **Remove** (click **Sure?** to confirm), and **Add note** next to **Only** adds a new note in that zone. In the notes manager you can hide each set's pins, **Remove** a set, or **Add** it back.

![Searching every note for crab](images/search.png)

## NM timers

Type `/mn nm` (or press **NM timers** in the map window) to open the NM Timers window. It covers 253 lottery and timed spawn NMs from the HorizonXI wiki.

![The NM Timers window searched for dunes](images/nm-timers.png)

- **Kills are recorded by themselves.** When an NM or one of its placeholders dies near you, or its defeat message shows up, the time of death (ToD) is saved. When an NM pops near you it shows as **UP**.
- **Timed NMs** (Argus, Simurgh, Bo'Who Warmonger...) show when the window opens, how long is left in it, and when it is due.
- **Lottery NMs** (Leaping Lizzy, Valkurm Emperor, Bloodpool Vorax...) show when the NM can pop again, and when the placeholder repops (the next chance). For Leaping Lizzy that's "can pop 5 min after death" and "Rock Lizard PH repops in 5m30s".
- Hover an NM's name for its zone, respawn window, placeholder name and ids, and the wiki's notes on its timing.
- **ToD** sets a time of death by hand (killed now, or some minutes ago), for the NM or its placeholder. **X** clears an NM's times.
- Tick an NM's box to **watch** it. Watched NMs stay at the top of the list, and you get a chat line 30 seconds before their placeholder repops.
- With **Chat alerts** on (the default), a line is printed in your chat log when an NM dies or pops and when its window opens. Only you see these lines.
- The map window shows a line with the timers running in the zone you're looking at.
- Show **This zone**, **Tracked** (NMs with a ToD or watched) or **All NMs**, and search by NM, placeholder or zone name.

Times are saved for all your characters in `HorizonXI\Game\config\addons\mapnotes\nm_times.lua`, using your PC's clock. With two characters logged in at the same time, each picks up the other's times within a few seconds. Only kills near you (or ones you enter) are known. Respawn times come from the HorizonXI wiki; where the wiki has none, LandSandBoat's values are used and the tooltip says so. Entity and placeholder ids come from LandSandBoat's zone data.

## Recording a path

Click **Record path** (in the map window or the manager) or type `/mn rec` to record the way you walk as a note. While it records:

![The Record Path window](images/record-path.png)

- A dot drops every 2 seconds while you move, so the dots trace your path. No dots drop while you stand still.
- To mark an NPC, door, ??? or anything else to interact with, target it and press **Mark target** (or type `/mn rec mark`). It drops a yellow numbered pin on it, labeled "Talk to / use <name>". You can change the label in the window, for example to "Trade the key". With nothing targeted, it marks your own spot.
- **Pause** / **Resume** stops and starts the dots. Pick the path color, then type the note's name and details.
- If you change zones, the part in the old zone is saved and recording goes on in the new zone as "(part 2)" and so on.
- Click **Save note** when you're done. The note's pin sits at the start of the path with the name and details, the path stays on the map as a trail of dots, and each mark becomes its own pin. **Cancel** throws the recording away.
- To delete a recorded path, right-click any of its pins and pick **Delete whole path**, or use **Delete whole path** in the note editor or **Delete path** in the notes manager. It asks once more, then removes the start pin, the dots and all the marks together.
- A saved path's dots show or hide with the **Recorded paths** checkbox, and its pins (the start pin and marks) with **Path notes**. The checkboxes on the full map set just that zone's map, and the minimap's **Dots** menu has its own **Recorded paths**. The ones in the manager set all maps, and `/mn paths` turns both on or off on all maps. The path you're recording always shows.

| Command | What it does |
| --- | --- |
| `/mn rec` | Start recording, or open the Record Path window again |
| `/mn rec mark [what to do]` | Mark your target (or your spot), optionally with a label |
| `/mn rec undo` | Remove the last mark |
| `/mn rec pause` / `/mn rec resume` | Pause or resume the dots |
| `/mn rec name <text>` / `/mn rec details <text>` | Set the note's name or details |
| `/mn rec color <color>` | Path color: red, blue, green, yellow, orange, purple, pink, cyan, white or black |
| `/mn rec save` / `/mn rec cancel` | Save the note, or throw the recording away |

Any of your own notes can get a pin color in the note editor.

## Notes for all your characters

Every note is shared by all your characters: a note added on one character shows up on the others too. That includes the notes from the wiki, which are added once for everyone. If two characters are logged in at the same time, a note one of them adds shows up on the other within a few seconds.

To keep a note for one character, open it in the editor and tick **Only this character**. Notes marked that way are listed with "(this character)" in the manager and only show for that character.

When you first load version 2.40, the notes of every character that has used mapnotes on this PC are combined into the shared set. A note that's exactly the same on two characters is kept once, and a wiki set is kept once.

## The notes manager

Type `/mn` to open the manager (or use **Manager** on the full map, or **Notes manager** in the minimap's **Dots** menu). It always stays in front of the map windows; only the note editor goes in front of it. In it you can:

- Add a note in your current zone, or open the map.
- Turn **Use this map instead of the game map** on or off.
- Turn **Always on top** on or off. It's on by default, and it keeps the map window and the other Map Notes windows in front of other addons' windows and the game menus. Other windows still come forward while you click or drag them. The same checkbox is at the top of the map window.
- Turn **Hide XIUI and other overlays while the map is open** on or off. It shows under Always on top and only works while that is on. It's on by default. XIUI and some other addons draw on a layer above every window, so no window can cover them. While the map is open, this setting hides Ashita's text and picture overlays, and XIUI hides itself the same way it does for the game map. They come back when the map closes.
- Turn **Show where I am on the map** on or off. It's on by default.
- Turn **New notes are for this character only** on or off. It's off by default, so new notes and recorded paths are shared by all your characters (`/mn charonly`).
- Set the default text size for notes.
- Set how visible your marker stays while you target something (**Me while targeting**), and whether **B** on an Xbox controller closes the full map.
- Show or hide each kind of pin (your notes, path notes, recorded paths and each wiki set) on every map at once.
- Pick a zone and see its notes in a list. Tick a note's checkbox to show it on the map, so you can show just some of them. Click a note's text to find it on the map, or use **Edit** and **Delete**. When a zone has more than 12 notes, the list scrolls in its own box so the manager doesn't grow too tall.

Map Notes windows can't be dragged off the screen. If part of one goes past an edge, it slides back on screen.

![The notes manager](images/manager.png)

## Editing a note

The note editor lets you:

- Change the text (up to about 1,000 characters, and it can span several lines).
- Choose whether the note is shown on the map.
- Tick **Only this character** to keep the note for the character you're on. Untick it to share it with all your characters again. For a recorded path, this applies to the whole path and its marks.
- Choose which floor the note is on, for zones with more than one map.
- Give the note its own text size.
- Give your own notes a pin color (Default is red when hidden, blue when shown).
- Use **Find on map** to jump to the note, or **Delete note** to remove it.

## Commands

| Command | What it does |
| --- | --- |
| `/mn` | Open or close the notes manager |
| `/mn map` | Open or close the map for your current zone |
| `/mn mini` | Turn the minimap on or off |
| `/mn add [text]` | Add a note in your current zone. Without text, it opens the editor |
| `/mn rec` | Record your path as a note (see Recording a path) |
| `/mn show` / `/mn hide` | Show or hide every note in your current zone |
| `/mn charonly` | Make new notes shared by all your characters (normal) or for this character only |
| `/mn size <8-48>` | Set the default note text size |
| `/mn autoopen` | Turn "use this map instead of the game map" on or off |
| `/mn me` / `/mn party` / `/mn alliance` | Turn the marker for you, your party or your alliance on or off |
| `/mn mobs` / `/mn npcs` / `/mn pcs` | Turn the dots for enemies, NPCs or other players on or off |
| `/mn paths` | Show or hide recorded paths on all maps (their dots and pins) |
| `/mn grid` | Show or hide your grid square above your arrow |
| `/mn pad` | Turn LT / RT flipping the full map on an Xbox controller on or off |
| `/mn clearmine` | Save your own notes and recorded paths to a backup file in the addon folder, then remove them (wiki notes stay) |
| `/mn restoremine` | Bring back the notes from the last backup |
| `/mn search [text]` | Open the search window, optionally with text already typed |
| `/mn wiki add expcamps` / `/mn wiki remove expcamps` | Add or remove the EXP camp notes (`cureburn`, `bstburn`, `bstsolo`, `coffers` or `clamming` for the other sets) |
| `/mn partylist` (or `/mn pl`) | Open or close the party locations list |
| `/mn nm [name]` | Open or close the NM timers. With a name, it opens the list searched for that name |
| `/mn nmalerts` | Turn the NM chat alerts on or off (on by default) |
| `/mn route` | Make the line to a note follow walkable paths, or go straight (on by default) |
| `/mn tline` | Turn the walking line to what you target on or off on both maps (on by default) |
| `/mn rulers` | Keep the grid letters and numbers in view at the full map's top and left edges, on or off (on by default) |
| `/mn fade <0-100>` | How visible your own marker stays while a target is marked (100 = no fade, default 35) |
| `/mn far` | Turn asking the server for far-away party/alliance positions on or off (on by default) |
| `/mn ping` | Turn the party ping when the full map opens on or off (on by default) |
| `/mn typing` | Turn hiding Map Notes windows while you type in chat on or off (on by default; the minimap always stays) |
| `/mn follow` | Turn "Follow me" on or off |
| `/mn where` | Print your position, floor and map spot (for troubleshooting a marker in the wrong place) |
| `/mn menu` | Print the name of the open game menu (for troubleshooting) |

`/mapnotes` works anywhere `/mn` does.

## Map pictures

The map pictures in `maps\` come from the [HorizonXI Wiki](https://horizonffxi.wiki/)'s interactive maps, which use the Remapster maps. There are 419 maps covering 142 zones.

Files are named by zone ID:

- `maps\<zone id>.jpg` for a zone with one map, for example `245.jpg` for Lower Jeuno.
- `maps\<zone id>_1.jpg`, `_2.jpg` and so on for zones with several floors.
- `maps\<zone name>.jpg` also works, for example `Lower Jeuno.jpg`.

`.png`, `.bmp` and `.dds` work as well. To add a map, drop a file with the right name into `maps\` and reopen the map window. If you replace a picture that was already there, type `/addon reload mapnotes` to see the new one.

## Saved data

Shared notes are saved in `HorizonXI\Game\config\addons\mapnotes\shared_notes.lua`. Settings and notes marked "Only this character" are saved per character by Ashita, in a folder for each character under `HorizonXI\Game\config\addons\mapnotes\`. Each note keeps its text, its position on the map, its floor, whether it's shown, its text size and its pin color. If the shared notes file is ever damaged and can't be read, mapnotes keeps a copy of it in the same folder (`shared_notes_damaged_<date>.lua`) before starting a new one.

Notes saved by version 1.x, which sat on top of the game's map, are moved onto the new maps automatically the first time you load version 2. They go on floor 1, so check that dungeon notes landed on the right floor.

## Limits

- An addon can't stop the game's own map from opening through the main menu or the game's map key, so mapnotes closes it right after it opens (it may show for a moment). Typing `/map` and an Ashita `/bind` open this map without the game's map at all.
- XIUI draws above every ImGui window. The map can only beat it by hiding it while the map is open (see the manager setting above).
- Your marker's position comes from the HorizonXI wiki's map data where it has it, and otherwise from the game's own map table, read the same way the boussole addon does. In some dungeons with many maps the wiki pictures may not line up one to one with the game's floors, so the marker can land on the wrong floor there. `/mn where` shows what mapnotes worked out.
- Far-away party and alliance members are only shown in the zone you're in, because the server only reports members in your zone.

## Window snapping

While you drag a window, its edges snap to the edges of other windows within 10 pixels: this addon's own windows, the windows of jcofer555's other addons that have it (eventtracker, xmacro, infomanager), and the edges of the screen. Side by side windows also line up their tops or bottoms, and stacked windows line up their left or right sides. It lives in `winsnap.lua`, which is the same file in each of those addons.
