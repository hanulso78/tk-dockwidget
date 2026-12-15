#!/usr/bin/env wish
# demo.tcl --
#   Docking demo for the dockwidget package.
#
#   - Drag a title bar (or a tab) to move a dock widget.  A blue rubber band
#     shows where it will be docked; release outside to leave it floating.
#   - Hold Control while dragging to prevent docking.  Escape cancels.
#   - Double-click a title bar to float / re-dock.
#   - Right-click a title bar or tab for the dock list menu.

set here [file dirname [file normalize [info script]]]
lappend auto_path [file join $here .. src]
package require dockwidget

wm title . "dockwidget demo"
wm geometry . 1100x720

# ----------------------------------------------------------------------
#  Main window
# ----------------------------------------------------------------------
set mw [dock::mainwindow .mw -dockoptions {allowtabbed allownested animated groupeddragging}]
ttk::label .status -anchor w -relief sunken -padding {4 1}
pack .status -side bottom -fill x
pack $mw -side top -fill both -expand 1

proc status {msg} {.status configure -text $msg}

# Central widget
text $mw.central -wrap word -undo 1 -borderwidth 0 -font TkFixedFont
$mw.central insert end "Central widget\n\n" {} \
    "Drag the dock title bars or tabs around.\n\n" {} \
    "  * over another dock (centre)  -> tabify\n" {} \
    "  * over another dock (edge)    -> split it\n" {} \
    "  * window edge of an empty area -> dock there\n" {} \
    "  * anywhere else               -> floating window\n\n" {} \
    "Ctrl+drag: no docking.   Esc: cancel.   Double-click title: float/dock.\n"
$mw setcentralwidget $mw.central

# ----------------------------------------------------------------------
#  Dock widgets
# ----------------------------------------------------------------------
proc makeDock {name title args} {
    set d [dock::dockwidget .mw.$name -title $title {*}$args]
    foreach ev {TopLevelChanged DockLocationChanged VisibilityChanged} {
        bind $d <<$ev>> [list status "[winfo name $d]: <<$ev>> %d"]
    }
    return $d
}

# Project tree
set d [makeDock project "Project"]
set tv [ttk::treeview $d.tree -show tree]
foreach {dir files} {src {dockwidget.tcl pkgIndex.tcl} demo {demo.tcl} screenshots {default.png}} {
    set id [$tv insert {} end -text $dir -open 1]
    foreach f $files {$tv insert $id end -text $f}
}
$d setwidget $tv

# Properties
set d [makeDock properties "Properties"]
set f [ttk::frame $d.f -padding 6]
foreach {k v} {Name dock1 Width 200 Height 150 Color #3d8ee8 Visible yes} {
    set r [llength [grid slaves $f -column 0]]
    ttk::label $f.l$r -text $k
    ttk::entry $f.e$r
    $f.e$r insert 0 $v
    grid $f.l$r $f.e$r -sticky ew -pady 2
}
grid columnconfigure $f 1 -weight 1
$d setwidget $f

# Output
set d [makeDock output "Output"]
text $d.t -height 6 -borderwidth 0 -font TkFixedFont
$d.t insert end "Build started...\nBuild finished: 0 errors, 0 warnings.\n"
$d setwidget $d.t

# Console (Tcl console)
set d [makeDock console "Console"]
set cf [ttk::frame $d.f]
text $cf.t -height 6 -borderwidth 0 -font TkFixedFont
ttk::entry $cf.e
pack $cf.e -side bottom -fill x
pack $cf.t -side top -fill both -expand 1
bind $cf.e <Return> {
    set cmd [%W get]
    %W delete 0 end
    catch {uplevel #0 $cmd} res
    .mw.console.f.t insert end "% $cmd\n$res\n"
    .mw.console.f.t see end
}
$cf.t insert end "Tcl console.  Try:  .mw dumplayout\n"
$d setwidget $cf

# Search
set d [makeDock search "Search"]
set sf [ttk::frame $d.f -padding 4]
ttk::entry $sf.e
listbox $sf.l -borderwidth 0 -height 5
foreach i {mainwindow dockwidget adddockwidget splitdockwidget tabifydockwidget savestate} {
    $sf.l insert end $i
}
pack $sf.e -side top -fill x
pack $sf.l -side top -fill both -expand 1 -pady {4 0}
$d setwidget $sf

# Toolbox: cannot float, cannot be closed, only left/right areas
set d [makeDock toolbox "Toolbox (left/right only)" \
           -features {movable} -allowedareas {left right}]
set tf [ttk::frame $d.f -padding 4]
foreach t {Select Move Rotate Scale} {
    ttk::button $tf.b$t -text $t
    pack $tf.b$t -side top -fill x -pady 1
}
$d setwidget $tf

# History: vertical title bar
set d [makeDock history "History" -features {closable movable floatable verticaltitlebar}]
listbox $d.l -borderwidth 0
foreach i {"Open file" "Edit" "Split view" "Undock Output"} {$d.l insert end $i}
$d setwidget $d.l

# ----------------------------------------------------------------------
#  Initial layout
# ----------------------------------------------------------------------
proc defaultLayout {} {
    set mw .mw
    $mw adddockwidget left   $mw.project
    $mw adddockwidget left   $mw.toolbox
    $mw adddockwidget right  $mw.properties
    $mw adddockwidget right  $mw.history
    $mw adddockwidget bottom $mw.output
    $mw splitdockwidget      $mw.output $mw.search horizontal
    $mw tabifydockwidget     $mw.output $mw.console
    $mw resizedocks [list $mw.project $mw.properties] {220 240} horizontal
    $mw resizedocks [list $mw.output] {170} vertical
    $mw.output raise
}
defaultLayout

# ----------------------------------------------------------------------
#  Menus
# ----------------------------------------------------------------------
menu .menu
. configure -menu .menu

menu .menu.file -tearoff 0
.menu add cascade -label File -menu .menu.file
.menu.file add command -label "Save layout"    -command saveLayout
.menu.file add command -label "Restore layout" -command restoreLayout
.menu.file add command -label "Reset layout"   -command resetLayout
.menu.file add separator
.menu.file add command -label "Dump layout"    -command {tk_messageBox -message [.mw dumplayout] -title Layout}
.menu.file add separator
.menu.file add command -label Exit -command exit

# View menu: Qt toggleViewAction() entries, rebuilt each time
menu .menu.view -tearoff 0 -postcommand fillView
.menu add cascade -label View -menu .menu.view
proc fillView {} {
    .menu.view delete 0 end
    foreach d [.mw dockwidgets] {
        .menu.view add checkbutton {*}[$d toggleviewaction]
    }
    .menu.view add separator
    .menu.view add command -label "Float Output" -command {.mw.output setfloating 1}
    .menu.view add command -label "Show all" -command {
        foreach d [.mw dockwidgets] {$d show}
    }
}

# Options menu: dock options and friends
menu .menu.opt -tearoff 0
.menu add cascade -label Options -menu .menu.opt
foreach {o label} {allownested "Allow nested docks"
                   allowtabbed "Allow tabbed docks"
                   forcetabbed "Force tabbed docks"
                   verticaltabs "Vertical tabs (left/right)"
                   groupeddragging "Grouped dragging (tab floating windows together)"
                   animated "Animated"} {
    set ::opt($o) [expr {$o in [.mw cget -dockoptions]}]
    .menu.opt add checkbutton -label $label -variable ::opt($o) -command applyOptions
}
proc applyOptions {} {
    set l {}
    foreach o [array names ::opt] {if {$::opt($o)} {lappend l $o}}
    .mw configure -dockoptions $l
}
.menu.opt add separator
set ::dragmode [.mw cget -dragmode]
.menu.opt add radiobutton -label "Drag: live (Qt)"     -variable ::dragmode -value live    -command {.mw configure -dragmode $::dragmode}
.menu.opt add radiobutton -label "Drag: outline"       -variable ::dragmode -value outline -command {.mw configure -dragmode $::dragmode}
.menu.opt add separator
set ::floatstyle [.mw cget -floatstyle]
.menu.opt add radiobutton -label "Floating: custom frame" -variable ::floatstyle -value custom -command {.mw configure -floatstyle $::floatstyle}
.menu.opt add radiobutton -label "Floating: native frame" -variable ::floatstyle -value native -command {.mw configure -floatstyle $::floatstyle}
.menu.opt add separator
set ::corners 0
.menu.opt add checkbutton -label "Left/right areas own the corners" -variable ::corners -command {
    foreach {c a} [expr {$::corners
        ? {topleft left bottomleft left topright right bottomright right}
        : {topleft top topright top bottomleft bottom bottomright bottom}}] {
        .mw setcorner $c $a
    }
}
menu .menu.opt.tabs -tearoff 0
.menu.opt add cascade -label "Tab position" -menu .menu.opt.tabs
set ::tabpos south
foreach p {north south west east} {
    .menu.opt.tabs add radiobutton -label $p -variable ::tabpos -value $p \
        -command {.mw settabposition all $::tabpos}
}

# ----------------------------------------------------------------------
#  Customisation examples (Style menu)
# ----------------------------------------------------------------------

# --- 1. Extra title bar buttons: addtitlebutton ------------------------
#   The command gets the dock widget appended.
.mw.output addtitlebutton clear -text Clear -tooltip "Clear the output" \
    -command {apply {d {[$d widget] delete 1.0 end; status "Output cleared"}}}
.mw.console addtitlebutton clear -text Clear -tooltip "Clear the console" \
    -command {apply {d {.mw.console.f.t delete 1.0 end}}}
.mw.search addtitlebutton help -text ? -tooltip "What is this?" \
    -command {apply {d {
        tk_messageBox -parent . -title [$d cget -title] \
            -message "A button added with\n\n  \$dock addtitlebutton name ?-text? ?-image? ?-command? ?-tooltip?"
    }}}

# --- 2. Header styles: the main window's -titlecommand ----------------
#   Called as  headerStyle dock titlebar event
#   event: layout | title | floating | docked | location
#   On "layout" the title bar has just been re-packed, so anything we add
#   (the icon below) has to be packed again there.
set ::headerStyle default
set ::headerIcons 0
set ::closeW [dock::titleimage close white]
set ::floatW [dock::titleimage float white]

proc headerColors {d} {
    set area [.mw dockwidgetarea $d]
    switch -- $::headerStyle {
        dark {
            if {[$d isfloating]} {return {#007acc white light}}
            return {#2d2d30 #f0f0f0 light}
        }
        area {
            if {[$d isfloating]} {return {#b39ddb black dark}}
            return [dict get {
                left   {#a5d6a7 black dark}  right  {#90caf9 black dark}
                top    {#ffe082 black dark}  bottom {#ffcc80 black dark}
            } [expr {$area eq "" ? "left" : $area}]]
        }
    }
    return {}
}

proc headerStyle {d bar event} {
    if {![winfo exists $bar.text]} return   ;# custom -titlebarwidget: leave it
    global origHeader
    if {![info exists origHeader]} {set origHeader [$bar cget -background]}
    if {$::headerStyle eq "classic"} {
        classicHeader $d $bar $event
        return
    }
    classicUndo $d $bar
    set c [headerColors $d]
    if {[llength $c]} {
        lassign $c bg fg imgs
    } else {
        set bg $origHeader; set fg black; set imgs dark
    }
    foreach w [concat $bar [winfo children $bar]] {
        catch {$w configure -background $bg}
        catch {$w configure -foreground $fg}
    }
    $bar.vtext itemconfigure t -fill $fg
    $bar.close configure -image [expr {$imgs eq "light" ? $::closeW : "dock::close"}]
    $bar.float configure -image [expr {$imgs eq "light" ? $::floatW : "dock::float"}]

    # icon: a small coloured square left of the title, dragging like it
    if {$::headerIcons} {
        if {![winfo exists $bar.icon]} {
            canvas $bar.icon -width 12 -height 12 -highlightthickness 0 -borderwidth 0
            $d titledrag $bar.icon
        }
        set hue [lsearch {project properties output console search toolbox history} [winfo name $d]]
        set col [lindex {#e53935 #8e24aa #1e88e5 #43a047 #fb8c00 #6d4c41 #00897b #546e7a} $hue]
        $bar.icon delete all
        $bar.icon create rectangle 1 1 11 11 -fill $col -outline $fg
        $bar.icon configure -background $bg
        if {"verticaltitlebar" in [$d features]} {
            pack $bar.icon -side bottom -pady {0 4} -after $bar.vtext
        } else {
            pack $bar.icon -side left -padx {4 0} -before $bar.text
        }
    } elseif {[winfo exists $bar.icon]} {
        destroy $bar.icon
    }
}
proc applyHeaderStyle {} {
    # re-setting the option refreshes every dock's title bar
    .mw configure -titlecommand headerStyle
    status "Header style: $::headerStyle[expr {$::headerIcons ? " + icons" : ""}]"
}

# --- 2b. "Classic": an old Motif-like pane look ---
#   - grey header, white while the pane has the keyboard focus
#   - a grip of two raised 3 pixel lines between the title and the buttons
#   - raised buttons: zoom (+/-), dock/undock and hide, from left to right
#   - groove border around the pane, "fleur" cursor over the header
#   - the dock widget's own float/close buttons are replaced: the title
#     command un-packs them and packs its own ones, every "layout" event
foreach {n data} {
    close {#define c_width 9
#define c_height 9
static unsigned char c_bits[] = {
 0x00,0x00,0x82,0x00,0x44,0x00,0x28,0x00,0x10,0x00,0x28,0x00,0x44,0x00,0x82,0x00,0x00,0x00};}
    float {#define f_width 9
#define f_height 9
static unsigned char f_bits[] = {
 0x00,0x00,0xfe,0x00,0xfe,0x00,0x82,0x00,0x82,0x00,0x82,0x00,0xfe,0x00,0x00,0x00,0x00,0x00};}
    plus {#define p_width 9
#define p_height 9
static unsigned char p_bits[] = {
 0x00,0x00,0x10,0x00,0x10,0x00,0x10,0x00,0xfe,0x00,0x10,0x00,0x10,0x00,0x10,0x00,0x00,0x00};}
    minus {#define m_width 9
#define m_height 9
static unsigned char m_bits[] = {
 0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xfe,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00};}
} {
    image create bitmap classic::$n -data $data
}
# Colours: "grey" is #bebebe in X11 (Tk on Windows maps "grey" to #808080,
# so the values are given here); the rest use the X11 Tk defaults.
array set classicColor {
    header        #bebebe
    headerActive  white
    label         #d9d9d9
    labelActive   white
    text          black
    textActive    black
    button        #d9d9d9
    buttonActive  #ececec
    pane          #d9d9d9
    sash          #d9d9d9
}
set ::activeDock ""
set ::zoomed ""

proc classicHeader {d bar event} {
    global classicColor
    set active [expr {$::activeDock eq $d}]
    # header frame and grip: -background grey / -activebackground white
    set bg [expr {$active ? $classicColor(headerActive) : $classicColor(header)}]
    # title label: Tk default colours, -state active uses white/black
    set lbg [expr {$active ? $classicColor(labelActive) : $classicColor(label)}]
    set fg [expr {$active ? $classicColor(textActive) : $classicColor(text)}]
    set vertical [expr {"verticaltitlebar" in [$d features]}]
    # built-in buttons out, own buttons in (re-done after every re-pack)
    pack forget $bar.close $bar.float
    foreach {n feat tip cmd} {
        close closable "Hide pane"        {apply {d {$d close}}}
        float floatable "Dock/Undock pane" {apply {d {$d setfloating [expr {![$d isfloating]}]}}}
        zoom  {}        "Zoom/Unzoom pane" classicZoom
    } {
        set b $bar.cl_$n
        if {$feat ne "" && $feat ni [$d features]} {destroy $b; continue}
        if {$n eq "zoom" && [$d isfloating]} {destroy $b; continue}
        if {![winfo exists $b]} {
            button $b -borderwidth 1 -relief raised -cursor left_ptr -takefocus 0 \
                -padx 0 -pady 0 -highlightthickness 0 -command [list {*}$cmd $d]
            bind $b <Enter> [list status $tip]
        }
        set img [expr {$n eq "zoom" ? ($::zoomed eq $d ? "classic::minus" : "classic::plus")
                                    : "classic::$n"}]
        $b configure -image $img -background $classicColor(button) \
            -activebackground $classicColor(buttonActive)
        pack $b -side [expr {$vertical ? "top" : "right"}] -padx 1 -pady 1
    }
    # buttons added with addtitlebutton: header colours, left of ours
    foreach name [$d titlebuttons] {
        set b [$d titlebutton $name]
        $b configure -background $classicColor(button) -foreground $classicColor(text)
        pack forget $b
        pack $b -side [expr {$vertical ? "top" : "right"}] -padx 1 -pady 1
    }
    # the grip: two raised lines filling the room between title and buttons
    set g $bar.cl_grip
    if {![winfo exists $g]} {
        frame $g -borderwidth 0
        frame $g.g1 -borderwidth 1 -relief raised
        frame $g.g2 -borderwidth 1 -relief raised
        foreach w [list $g $g.g1 $g.g2] {$d titledrag $w; $w configure -cursor fleur}
    }
    if {$vertical} {
        $g.g1 configure -width 3 -height 0
        $g.g2 configure -width 3 -height 0
        pack $g.g1 $g.g2 -side left -fill y -expand 1 -padx 1
        pack $bar.vtext -side top -fill none -expand 0
        pack $g -side top -fill y -expand 1 -pady 2 -after $bar.vtext
    } else {
        $g.g1 configure -height 3 -width 0
        $g.g2 configure -height 3 -width 0
        pack $g.g1 $g.g2 -side top -fill x -expand 1 -pady 1
        pack $bar.text -side left -fill none -expand 0
        pack $g -side left -fill x -expand 1 -padx 2 -after $bar.text
    }
    foreach w [list $bar $g $g.g1 $g.g2] {$w configure -background $bg}
    foreach w [list $bar.text $bar.vtext] {$w configure -background $lbg}
    foreach w [list $bar $bar.text $bar.vtext] {$w configure -cursor fleur}
    $bar.text configure -foreground $fg
    $bar.vtext itemconfigure t -fill $fg
    # groove border around the pane content
    [$d childsite] configure -relief groove -borderwidth 2 -background $classicColor(pane)
}

proc classicUndo {d bar} {
    foreach w [winfo children $bar] {
        if {[string match *.cl_* $w]} {destroy $w}
    }
    foreach w [list $bar $bar.text $bar.vtext] {$w configure -cursor {}}
    set cs [$d childsite]
    $cs configure -relief flat -borderwidth 0 -background [lindex [$cs configure -background] 3]
    if {$::zoomed eq $d} {classicZoom $d}
}

# The pane holding the focus is highlighted
bind all <FocusIn> {+classicFocus %W}
proc classicFocus {w} {
    if {$::headerStyle ne "classic" || ![winfo exists $w]} return
    set docks [.mw dockwidgets]
    while {$w ne "" && $w ni $docks} {set w [winfo parent $w]}
    if {$w eq "" || $w eq $::activeDock} return
    set old $::activeDock
    set ::activeDock $w
    foreach d [list $old $w] {
        if {$d ne "" && [winfo exists $d]} {headerStyle $d [$d titlebar] focus}
    }
}

# Zoom: show only this pane (the central widget is taken
# out of the layout too); again: put everything back
proc classicZoom {d} {
    if {$::zoomed eq ""} {
        set ::zoomState [.mw savestate 1]
        set ::zoomCentral [.mw centralwidget]
        set ::zoomed $d
        foreach o [.mw dockwidgets] {if {$o ne $d} {$o hide}}
        .mw setcentralwidget ""
    } else {
        set ::zoomed ""
        .mw setcentralwidget $::zoomCentral
        .mw restorestate $::zoomState 1
    }
    .mw configure -titlecommand headerStyle   ;# refresh the +/- icons
}

proc classicPreset {} {
    set ::headerStyle classic
    set ::headerIcons 0
    set ::sashStyle classic
    set ::dragmode outline
    .mw configure -dragmode outline -previewcolor black
    applySashStyle
    applyHeaderStyle
    status "Classic look: grey/white headers, grip, raised buttons, outline drag"
}

.mw configure -titlecommand headerStyle

# --- 3. Splitter styles: -sashcolor / -sashrelief / -sashcommand -------
#   -sashcommand is called for every splitter after each rebuild:
#     sashStyle mainwindow panedwindow orient where
#   where = left/right/top/bottom inside a dock area, "main" otherwise.
set ::sashStyle default
proc sashStyle {mw pw orient where} {
    # every style: double-click a splitter to give its panes equal sizes
    bind $pw <Double-Button-1> {sashEqualize %W %x %y}
    bind $pw <Motion> {}
    bind $pw <Leave>  {}
    switch -- $::sashStyle {
        hover {
            # highlight the splitter under the mouse
            set base [$pw cget -background]
            bind $pw <Motion> [list sashHover %W %x %y $base]
            bind $pw <Leave>  [list %W configure -background $base]
        }
        area {
            $pw configure -background [dict get {
                main #9e9e9e left #66bb6a right #42a5f5 top #ffca28 bottom #ffa726
            } $where]
        }
    }
}
proc sashHover {pw x y base} {
    set on [expr {[llength [$pw identify $x $y]] == 2}]
    $pw configure -background [expr {$on ? "#3d8ee8" : $base}]
}
proc sashEqualize {pw x y} {
    if {[llength [$pw identify $x $y]] != 2} return
    set panes [$pw panes]
    set n [llength $panes]
    set horiz [expr {[$pw cget -orient] eq "horizontal"}]
    set total [expr {$horiz ? [winfo width $pw] : [winfo height $pw]}]
    set sw [expr {[$pw cget -sashwidth] + 2 * [$pw cget -sashpad]}]
    set each [expr {($total - $sw * ($n - 1)) / double($n)}]
    for {set i 0} {$i < $n - 1} {incr i} {
        set pos [expr {round(($i + 1) * $each + $i * $sw)}]
        if {$horiz} {$pw sash place $i $pos 0} else {$pw sash place $i 0 $pos}
    }
    status "Splitter panes equalized"
}
proc applySashStyle {} {
    switch -- $::sashStyle {
        thick   {.mw configure -sashwidth 8 -sashrelief raised -sashcolor {}}
        classic {.mw configure -sashwidth 3 -sashrelief flat -sashcolor $::classicColor(sash)}
        default - hover - area {.mw configure -sashwidth 5 -sashrelief flat -sashcolor {}}
    }
    .mw configure -sashcommand sashStyle   ;# re-applies to every splitter
    status "Splitter style: $::sashStyle (double-click a splitter to equalize)"
}
.mw configure -sashcommand sashStyle

menu .menu.style -tearoff 0
.menu add cascade -label Style -menu .menu.style
.menu.style add command -label "Classic look (all of it)" -command classicPreset
.menu.style add separator
.menu.style add command -label "Header style (-titlecommand)" -state disabled
foreach {v label} {default "  Default" dark "  Dark (floating: blue)" area "  Colour by dock area"
                   classic "  Classic: grey/white, grip, raised buttons"} {
    .menu.style add radiobutton -label $label -variable ::headerStyle -value $v -command applyHeaderStyle
}
.menu.style add checkbutton -label "  Icons in title bars" -variable ::headerIcons -command applyHeaderStyle
.menu.style add separator
.menu.style add command -label "Splitter style (-sashcommand)" -state disabled
foreach {v label} {default "  Default" thick "  Thick, raised" hover "  Highlight on hover"
                   area "  Colour by dock area"
                   classic "  Classic: Tk default 3px"} {
    .menu.style add radiobutton -label $label -variable ::sashStyle -value $v -command applySashStyle
}
.menu.style add separator
.menu.style add command -label "Title buttons: Output/Console \"Clear\", Search \"?\" (addtitlebutton)" -state disabled

# ----------------------------------------------------------------------
#  Layout persistence (Qt saveState / restoreState)
# ----------------------------------------------------------------------
set layoutFile [file join $here layout.dat]
set initialState [.mw savestate 1]

#   The file holds a dict:
#     format  dockdemo-2
#     state   .mw savestate 1 of the normal (un-zoomed) layout
#     zoomed  -name of the zoomed dock widget, or ""
#     style   Style/Options menu settings (the zoom button needs "classic")
#   A file with only a savestate (older demo) is still accepted.

# Leave the zoom without restoring the layout saved when zooming
proc zoomClear {} {
    if {$::zoomed eq ""} return
    set ::zoomed ""
    .mw setcentralwidget $::zoomCentral
}

proc saveLayout {} {
    set zoomed [expr {$::zoomed ne "" ? [$::zoomed cget -name] : ""}]
    set data [dict create format dockdemo-2 \
        state  [expr {$zoomed ne "" ? $::zoomState : [.mw savestate 1]}] \
        zoomed $zoomed \
        style  [dict create header $::headerStyle icons $::headerIcons \
                    sash $::sashStyle dragmode [.mw cget -dragmode] \
                    previewcolor [.mw cget -previewcolor]]]
    set fh [open $::layoutFile w]
    puts $fh $data
    close $fh
    status "Layout saved to $::layoutFile[expr {$zoomed ne "" ? " (zoomed: $zoomed)" : ""}]"
}

proc restoreLayout {} {
    if {![file exists $::layoutFile]} {status "No saved layout"; return}
    set fh [open $::layoutFile]
    set content [read $fh]
    close $fh
    if {[catch {dict get $content format} fmt] || $fmt ne "dockdemo-2"} {
        set content [dict create state $content zoomed "" style {}]
    }
    zoomClear
    if {![.mw restorestate [dict get $content state] 1]} {
        status "Layout version mismatch"
        return
    }
    set style [dict get $content style]
    if {[dict size $style]} {
        set ::headerStyle [dict get $style header]
        set ::headerIcons [dict get $style icons]
        set ::sashStyle   [dict get $style sash]
        set ::dragmode    [dict get $style dragmode]
        .mw configure -dragmode $::dragmode -previewcolor [dict get $style previewcolor]
        applySashStyle
        applyHeaderStyle
    }
    set msg "Layout restored"
    set name [dict get $content zoomed]
    if {$name ne ""} {
        foreach d [.mw dockwidgets] {
            if {[$d cget -name] eq $name} {
                classicZoom $d
                set msg "Layout restored (zoomed: $name)"
                break
            }
        }
    }
    status $msg
}

proc resetLayout {} {
    zoomClear
    .mw restorestate $::initialState 1
    .mw configure -titlecommand headerStyle   ;# refresh the zoom icons
    status "Layout reset"
}

bind .mw <<TabifiedDockWidgetActivated>> {status "tab activated: %d"}
status "Ready - drag a title bar or a tab"
