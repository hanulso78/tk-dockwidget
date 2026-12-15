# dockwidget: dock widgets for Tk (TclOO)

A docking framework for Tk written in **TclOO**. Docks can be dragged, tabbed, split, floated and saved/restored, with behaviour modelled on Qt's dock widgets.

![Default look](screenshots/default.png)

- Requirements: Tcl/Tk **8.6 or later** only.
- Source: [src/dockwidget.tcl](src/dockwidget.tcl), [src/pkgIndex.tcl](src/pkgIndex.tcl)
- Demo: [demo/demo.tcl](demo/demo.tcl) (`wish demo/demo.tcl`)

```tcl
lappend auto_path /path/to/src
package require dockwidget

dock::mainwindow .mw -dockoptions {allowtabbed allownested}
pack .mw -fill both -expand 1

text .mw.edit
.mw setcentralwidget .mw.edit

dock::dockwidget .mw.out -title Output          ;# a dock must be a child of .mw
text .mw.out.t
.mw.out setwidget .mw.out.t

dock::dockwidget .mw.prj -title Project
.mw adddockwidget bottom .mw.out
.mw adddockwidget left   .mw.prj
```

## Screenshots

| | |
|---|---|
| ![Dragging a dock](screenshots/drag.png) | ![Floating dock](screenshots/floating.png) |
| Dragging a title bar: the drop position is previewed | A floating dock (`-floatstyle custom`) |
| ![Classic style](screenshots/classic.png) | ![Custom title bars](screenshots/custom.png) |
| A classic look, made with callbacks only | Title bar and splitter callbacks |
| ![Floating group](screenshots/group.png) | |
| Two floating docks tabbed together (`groupeddragging`) | |

## User interaction

| Action | Result |
|---|---|
| Drag a title bar | The dock floats at once and follows the mouse; where it will land is previewed as a translucent blue rectangle |
| Drop on the middle of another dock (group) (the middle 2/3 in each direction) | Tabify. The new tab goes first; dropping on the tab row puts it at that tab's place |
| Drop on the edge of another dock | Split that dock. The dragged dock keeps its own size; when the split runs the same way, the space is taken from that dock |
| Drop on the window edge (80 px) next to an empty dock area | Dock into that area |
| Drop outside the window or where there is no target (including over the central widget) | Stays a floating window |
| Drag a tab | Takes only that dock out of the tab group |
| Double-click the title bar / float button | Floating ↔ redock at the original place |
| Ctrl + drag | Do not dock |
| Esc (while dragging) | Cancel and go back |
| Right-click a title bar or tab | Show/hide menu for all docks (Qt `createPopupMenu`) |
| Drag the floating window border | Resize (with `-floatstyle custom`) |
| Drop on another floating dock (with `groupeddragging`) | The two become one floating window with tabs at the bottom |
| Drag the title bar of a floating group | Moves the whole group; dropped on the main window, all its docks are docked as tabs |
| Click or drag a tab of a floating group | Shows that dock, or takes only that dock out of the group |

A floating or hidden dock leaves a placeholder in the layout, so when it is docked again or shown it goes back
to its old place and size. While it is away its neighbours cover its place, so the dock area and the central widget keep their size (as in Qt).

Drop targets follow Qt's rules. When `allownested` is off,
edge drops only happen in the split direction (the area's natural direction).

With `animated` (on by default, as in Qt) the preview glides from one drop target to the next, and a dropped window glides into its place before it is docked.
The length of these animations is `::dock::animtime` (ms, default 150; 0 turns them off).

The title bar icons follow `tk scaling`: at 150% or 200% they are drawn at 15 or 20 pixels instead of 10.
Set `::dock::iconscale` (default `auto`) to a number such as `1.5` before the first dock widget is created to choose the size yourself.

## API

### `dock::mainwindow path ?options?`

| Option | Description |
|---|---|
| `-dockoptions` | Any of `allownested allowtabbed forcetabbed verticaltabs animated groupeddragging`. Default `{allowtabbed animated}`, as in Qt. `groupeddragging`: floating docks can be tabbed together. `animated`: drop preview and landing animations |
| `-floatstyle` | `custom` (frameless window with its own title bar and border resizing; default) / `native` (OS tool window) |
| `-dragmode` | `live` (Qt style, default) / `outline` (the dock stays put and only an outline moves until the drop) |
| `-minsize`, `-sashwidth`, `-previewcolor` | Minimum pane size, splitter width, preview colour |
| `-sashcolor`, `-sashrelief` | Splitter colour (default: window background), relief (default `flat`) |
| `-sashcommand cmd` | Decoration callback called for each splitter (see "Customisation" below) |
| `-titlecommand cmd` | Title bar callback used by every dock that has no `-titlecommand` of its own |

| Method | Qt |
|---|---|
| `setcentralwidget w` / `centralwidget` | `setCentralWidget` / `centralWidget` |
| `adddockwidget area dock ?orient?` | `addDockWidget` |
| `splitdockwidget first second orient` | `splitDockWidget` |
| `tabifydockwidget first second` | `tabifyDockWidget` |
| `tabifieddockwidgets dock` | `tabifiedDockWidgets` |
| `removedockwidget dock` / `restoredockwidget dock` | `removeDockWidget` / `restoreDockWidget` |
| `dockwidgetarea dock` | `dockWidgetArea` (`""` when floating) |
| `resizedocks docks sizes orient` | `resizeDocks` |
| `setcorner corner area` / `corner corner` | `setCorner` / `corner` (`topleft` etc.) |
| `settabposition areas pos` / `tabposition area` | `setTabPosition` / `tabPosition` |
| `setdocknestingenabled bool` / `isdocknestingenabled` | same |
| `savestate ?ver?` / `restorestate state ?ver?` | `saveState` / `restoreState` (docks matched by `-name`) |
| `createpopupmenu` | `createPopupMenu` |
| `sashes` | Current splitters as `{panedwindow orient where}` |
| `dockwidgets`, `layout`, `dumplayout`, `droptarget dock X Y` | Queries and debugging |

Virtual event: `<<TabifiedDockWidgetActivated>>` (`%d` = dock)

### `dock::dockwidget path ?options?`

| Option | Description |
|---|---|
| `-title` | Title (title bar, tab, floating window title) |
| `-features` | `closable movable floatable verticaltitlebar` (`all`/`none`). Default `closable floatable movable` |
| `-allowedareas` | `left right top bottom` (`all`/`none`) |
| `-floating` | Boolean |
| `-titlebarwidget` | Custom title bar widget (`setTitleBarWidget`) |
| `-titlecommand cmd` | Title bar decoration callback (see "Customisation" below) |
| `-name` | objectName used by `savestate` (default: the window name) |

| Method | Qt |
|---|---|
| `setwidget w` / `widget` / `childsite` | `setWidget` / `widget` (`childsite` is the content frame) |
| `setfloating bool ?geom?` / `isfloating` | `setFloating` / `isFloating` |
| `show` `hide` `close` `setvisible b` `isvisible` `raise` | same (`close` is ignored unless `closable`) |
| `toggleviewaction` | `toggleViewAction`: `$menu add checkbutton {*}[$d toggleviewaction]` |
| `addtitlebutton name ?-text? ?-image? ?-command? ?-tooltip?` | Add a button to the title bar (next to float/close). The dock path is appended to the command |
| `removetitlebutton name` / `titlebuttons` / `titlebutton name` | Remove a button / list them / its path |
| `titledrag w` | Make widget w, placed in the title bar, drag, double-click and right-click like the title bar |
| `titlebar` | The built-in title bar frame (`.text` label, `.vtext` vertical canvas, `.float`, `.close` buttons) |
| `setfeatures` `features` `hasfeature` | `setFeatures` / `features` |
| `setallowedareas` `allowedareas` `isareaallowed` | same |

Virtual events (value in `%d`): `<<TopLevelChanged>>`, `<<DockLocationChanged>>`,
`<<VisibilityChanged>>`, `<<FeaturesChanged>>`, `<<AllowedAreasChanged>>`

## Customisation (title bar and splitter callbacks)

Callbacks are command prefixes called at global level. An error in a callback is reported through `bgerror` and the layout keeps working.
All the examples below are in the demo's **Style** menu ("Customisation examples" in `demo/demo.tcl`).

**Classic look** (top of the Style menu) is an old Motif-like pane look made with callbacks only.
It has a grey header (white for the dock with focus), a raised two-line grip between the title and the buttons,
raised zoom (+/−), float/dock and hide buttons, a groove border around the content,
the fleur cursor on the header, black outline dragging (`-dragmode outline -previewcolor black`) and Tk's default 3 px splitters.
It removes the built-in float/close buttons on the `layout` event and packs its own, so it also shows how to replace a whole title bar.
Zoom (+) hides every other dock, and pressing it again restores the layout saved with `savestate`
(the central widget is also taken out with `setcentralwidget ""` for a while, so the zoomed dock fills the whole window).
The demo's File → Save layout also saves the zoom state and the Style menu settings in `demo/layout.dat`,
and Restore layout brings the style back and zooms the same dock again.

### Title bar: `-titlecommand`

```tcl
proc header {dock bar event} { ... }
.mw configure -titlecommand header        ;# default for all docks
.mw.output configure -titlecommand other  ;# this dock only
```

| event | When |
|---|---|
| `layout` | Right after the title bar is laid out again (creation, `-features` change, callback set or changed, added to a main window) |
| `title` | `-title` changed |
| `floating` / `docked` | Floated / docked |
| `location` | Moved to another dock area (area `""` when floating) |

After `layout` every widget in the title bar has been packed again, so pack your own widgets (icons and so on) again each time.
When changing colours, `dock::titleimage close|float color` makes float/close icons in the colour you want.

```tcl
set closeW [dock::titleimage close white]
proc header {d bar event} {
    set bg [expr {[$d isfloating] ? "#007acc" : "#2d2d30"}]
    foreach w [concat $bar [winfo children $bar]] {catch {$w configure -background $bg -foreground white}}
    $bar.vtext itemconfigure t -fill white
    $bar.close configure -image $::closeW
}
.mw.output addtitlebutton clear -text Clear -tooltip "Clear" \
    -command {apply {d {[$d widget] delete 1.0 end}}}
```

### Splitters: `-sashcolor`, `-sashrelief`, `-sashcommand`

Splitters (panedwindows) are created anew whenever the layout changes, so `-sashcommand` is called for each splitter every time.

```tcl
proc sash {mw pw orient where} {   ;# where: left right top bottom | main
    $pw configure -background [expr {$where eq "main" ? "#9e9e9e" : "#66bb6a"}]
    bind $pw <Double-Button-1> {...}   ;# e.g. the demo's "double-click to split evenly"
}
.mw configure -sashcommand sash
```

The splitter width is used in size calculations, so do not change `-sashwidth` in the callback; use the main window's `-sashwidth` option.
A strip that follows the title bar colour (`$dock.__tback`) lies behind each title bar, so the title bar does not flicker while a splitter drag widens the dock.
The strip takes the title bar's `-background` whenever the dock is resized, so callbacks or other code may change the title bar colour freely.
On a floating dock (`-floatstyle custom`) the strip is cut to the title bar's length so it does not paint the window's inner padding.
The built-in title bar buttons (close, float, and buttons added with `addtitlebutton`) follow the title bar colour, as if their background were transparent. A button given its own colour keeps it.
While a splitter is dragged, pending redraws are finished after each step before the next one (the `::dock::Sash` bindtag), so title bars with many buttons leave no pieces of other widgets behind.

## Design

- Each dock area is a **split tree** data model whose leaves are tab groups.
  The `panedwindow`/`ttk::notebook` hierarchy is rebuilt from the model whenever the structure changes.
- Sizes are remembered only per leaf (dock group); the sizes of split nodes and of a whole dock area are computed from the leaves
  (sum along the split direction, maximum across it). The place of a closed or floating dock counts in the sum along the split direction,
  and on screen a neighbour borrows it (the borrowed amount is not remembered). So floating and redocking again and again
  never makes the area or central sizes drift.
- The actual sizes are recorded just before each rebuild, but not during a live drag (so a neighbour filling a gap is not recorded).
  When the window is resized the central widget absorbs the change, as in Qt.
- Floating uses Tk 8.6's `wm manage` / `wm forget`.
- The common TclOO base class `dock::Megawidget` handles `configure`/`cget` (with option database support), method delegation to the hull frame,
  and tying the window's lifetime to the object's.

## Known limitations

- Toolbars and status bars of the main window are not implemented.
- A floating group holds tabs only; docks cannot be split side by side inside it. Its docks stay separate windows that share one place and size, and only the one in front is shown.
- Only the dragged window is animated; docks already in place do not slide aside while dragging as they do in Qt.
- Mixed corners: an area takes the full height only when both corners on one side belong to the same left/right area.
- The translucent preview of `-floatstyle custom` is translucent only where `wm attributes -alpha` is supported (Windows, macOS, X11 with a compositor).

## Acknowledgements

The dock behaviour follows Qt's dock widgets, and some ideas come from `mtipanemgr.itk` in Brian S. Griffin's mtiwidgets.

## License

MIT. See [LICENSE](LICENSE).
