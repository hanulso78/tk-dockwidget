# dockwidget.tcl --
#
#   Docking framework for Tk, written in TclOO (behaviour modelled on Qt).
#
#   Needs nothing but Tcl/Tk 8.6 ([wm manage]/[wm forget] + TclOO).
#
#   Two widget commands are provided:
#
#     dock::mainwindow pathName ?options?    (main window with dock areas)
#     dock::dockwidget pathName ?options?    (dock widget)
#
#   Main window layout (Qt default corners):
#
#     +-----------------------------------+
#     |            top dock area          |
#     +------+---------------------+------+
#     | left |   central widget    | right|
#     | area |                     | area |
#     +------+---------------------+------+
#     |          bottom dock area         |
#     +-----------------------------------+
#
#   Every dock area holds a tree of splits (nested panedwindows) whose leaves
#   are tab groups (ttk::notebook when more than one dock is visible).  The
#   tree is a pure data model; the widget hierarchy is rebuilt from it after
#   each structural change, which keeps the layout code simple and robust.
#
# ----------------------------------------------------------------------
#  Ideas taken from mtiwidgets' mtipanemgr.itk (Brian S. Griffin).
# ----------------------------------------------------------------------

package require Tcl 8.6-
package require Tk 8.6-

namespace eval ::dock {
    variable version 2.0
    variable dragThreshold 6
    variable areas {left right top bottom}
    variable initialized 0
    # title bar icon scale: auto (from tk scaling) or a number such as 1.5
    variable iconscale auto
    # length of the animations of the "animated" dock option, in ms
    variable animtime 150
    namespace eval hull {}
}

# ======================================================================
#  Utilities
# ======================================================================

# Title bar button bitmaps: 10x10 "close" (x) and "float/restore"
set ::dock::bitmap(close) {
    #define c_width 10
    #define c_height 10
    static unsigned char c_bits[] = {
        0x00,0x00, 0x86,0x01, 0xce,0x01, 0xfc,0x00, 0x78,0x00,
        0x78,0x00, 0xfc,0x00, 0xce,0x01, 0x86,0x01, 0x00,0x00};
}
set ::dock::bitmap(float) {
    #define f_width 10
    #define f_height 10
    static unsigned char f_bits[] = {
        0xf8,0x03, 0x08,0x02, 0x7f,0x02, 0x41,0x02, 0x41,0x02,
        0x41,0x02, 0xc1,0x03, 0x41,0x00, 0x41,0x00, 0x7f,0x00};
}

# Public: a new bitmap image of a title bar button (close or float) in the
# given colour, for restyled title bars:  $dock titlebar .close configure -image
proc ::dock::titleimage {which color} {
    if {$which ni {close float}} {
        return -code error "bad image \"$which\": must be close or float"
    }
    image create bitmap -foreground $color -data [_iconData $which]
}

# Scale factor of the title bar icons: ::dock::iconscale, or with "auto"
# [tk scaling] relative to 96 dpi, in quarter steps (1, 1.25, 1.5, 2 ...).
proc ::dock::iconScale {} {
    variable iconscale
    if {[string is double -strict $iconscale] && $iconscale > 0} {return $iconscale}
    set f [expr {round([tk scaling] / (96 / 72.0) * 4) / 4.0}]
    expr {max(1.0, $f)}
}

# XBM data of a title bar icon at the current icon scale.  At scale 1 the
# hand made bitmaps above are used; larger icons are drawn again at their
# size so that the strokes stay even.
proc ::dock::_iconData {which} {
    set f [iconScale]
    if {$f == 1} {return $::dock::bitmap($which)}
    set n [expr {int(round(10 * $f))}]
    set t [expr {max(1, int(round($f)))}]
    set px {}
    for {set y 0} {$y < $n} {incr y} {
        for {set x 0} {$x < $n} {incr x} {
            set on 0
            if {$which eq "close"} {
                # two diagonals, about 2 pixels thick at scale 1
                set m [expr {round($f)}]
                if {$x >= $m && $x < $n - $m && $y >= $m && $y < $n - $m} {
                    set c [expr {($n - 1) / 2.0}]
                    set r [expr {0.8 * $f}]
                    set on [expr {abs(($x - $c) - ($y - $c)) / sqrt(2) <= $r
                               || abs(($x - $c) + ($y - $c)) / sqrt(2) <= $r}]
                }
            } else {
                # a window (thick top edge) in front of another one
                set fx [expr {int(round(6.4 * $f))}]  ;# front: 0..fx
                set fy [expr {int(round(3 * $f))}]    ;#        fy..n-1
                set bx [expr {int(round(3 * $f))}]    ;# back:  bx..n-1
                set by [expr {int(round(6.4 * $f))}]  ;#        0..by
                if {$x <= $fx && $y >= $fy} {
                    set on [expr {$x < $t || $x > $fx - $t || $y < $fy + 2 * $t || $y > $n - 1 - $t}]
                } elseif {$x >= $bx && $y <= $by} {
                    set on [expr {$x < $bx + $t || $x > $n - 1 - $t || $y < $t || $y > $by - $t}]
                }
            }
            if {$on} {lappend px $x $y}
        }
    }
    set bpr [expr {($n + 7) / 8}]
    set bytes [lrepeat [expr {$bpr * $n}] 0]
    foreach {x y} $px {
        set i [expr {$y * $bpr + $x / 8}]
        lset bytes $i [expr {[lindex $bytes $i] | (1 << ($x % 8))}]
    }
    set hex [join [lmap b $bytes {format 0x%02x $b}] ,]
    return "#define i_width $n\n#define i_height $n\nstatic unsigned char i_bits\[\] = {\n$hex};"
}

proc ::dock::_init {} {
    variable initialized
    if {$initialized} return
    set initialized 1

    image create bitmap dock::close -foreground #303030 -data [_iconData close]
    image create bitmap dock::float -foreground #303030 -data [_iconData float]

    # Destroy hook shared by all megawidgets
    bind ::dock::Destroy <Destroy> {::dock::_destroyed %W}

    # Title bar dragging (title frame, label and vertical canvas)
    bind ::dock::Title <ButtonPress-1>   {::dock::_titleEvent press   %W %X %Y %s}
    bind ::dock::Title <B1-Motion>       {::dock::_titleEvent motion  %W %X %Y %s}
    bind ::dock::Title <ButtonRelease-1> {::dock::_titleEvent release %W %X %Y %s}
    bind ::dock::Title <Double-Button-1> {::dock::_titleEvent double  %W %X %Y %s}
    bind ::dock::Title <ButtonPress-3>   {::dock::_titleEvent menu    %W %X %Y %s}
    bind ::dock::Title <KeyPress-Escape> {::dock::_titleEvent cancel  %W %X %Y %s}

    # Resize border of floating dock widgets
    bind ::dock::Border <Motion>          {::dock::_borderEvent motion  %W %x %y %X %Y}
    bind ::dock::Border <Leave>           {::dock::_borderEvent leave   %W %x %y %X %Y}
    bind ::dock::Border <ButtonPress-1>   {::dock::_borderEvent press   %W %x %y %X %Y}
    bind ::dock::Border <B1-Motion>       {::dock::_borderEvent drag    %W %x %y %X %Y}
    bind ::dock::Border <ButtonRelease-1> {::dock::_borderEvent release %W %x %y %X %Y}
    # keep the strip behind the title bar in the title bar's colour
    bind ::dock::Border <Configure> {::dock::_titleBack %W}
    bind ::dock::Sash <B1-Motion> {::dock::_sashDrawn}

    # Dragging tabs out of a tab group
    bind ::dock::Tabs <ButtonPress-1>   {::dock::_tabEvent press   %W %x %y %X %Y %s}
    bind ::dock::Tabs <B1-Motion>       {::dock::_tabEvent motion  %W %x %y %X %Y %s}
    bind ::dock::Tabs <ButtonRelease-1> {::dock::_tabEvent release %W %x %y %X %Y %s}
    bind ::dock::Tabs <ButtonPress-3>   {::dock::_tabEvent menu    %W %x %y %X %Y %s}
    bind ::dock::Tabs <KeyPress-Escape> {::dock::_tabEvent cancel  %W %x %y %X %Y %s}
}

proc ::dock::_destroyed {w} {
    if {[info object isa object ::$w]} {
        catch {::$w destroy}
    }
}

proc ::dock::_isa {w class} {
    expr {$w ne "" && [winfo exists $w]
          && [info object isa object ::$w]
          && [info object isa typeof ::$w $class]}
}
proc ::dock::_isDock {w} { _isa $w ::dock::DockWidget }
proc ::dock::_isMain {w} { _isa $w ::dock::MainWindow }

proc ::dock::_rect {w} {
    set x [winfo rootx $w]
    set y [winfo rooty $w]
    list $x $y [expr {$x + [winfo width $w]}] [expr {$y + [winfo height $w]}]
}

proc ::dock::_inRect {x y r} {
    lassign $r x1 y1 x2 y2
    expr {$x >= $x1 && $x < $x2 && $y >= $y1 && $y < $y2}
}

proc ::dock::_background {} {
    set bg [ttk::style lookup . -background]
    if {$bg eq ""} {set bg [. cget -background]}
    return $bg
}

proc ::dock::_shade {color factor} {
    lassign [winfo rgb . $color] r g b
    format #%02x%02x%02x {*}[lmap c [list $r $g $b] {
        expr {max(0, min(255, int($c / 257.0 * $factor)))}
    }]
}

proc ::dock::_bool {v} {
    if {![string is boolean -strict $v]} {
        return -code error "expected boolean value but got \"$v\""
    }
    expr {$v ? 1 : 0}
}

proc ::dock::_checkArea {a} {
    variable areas
    if {$a ni $areas} {
        return -code error "bad area \"$a\": must be [join $areas {, }]"
    }
}

proc ::dock::_checkOrient {o} {
    switch -- $o {
        h - horizontal {return horizontal}
        v - vertical   {return vertical}
    }
    return -code error "bad orientation \"$o\": must be horizontal or vertical"
}

proc ::dock::_normFeatures {f} {
    set valid {closable movable floatable verticaltitlebar}
    set r {}
    foreach x $f {
        switch -- $x {
            all  {lappend r closable movable floatable}
            none {}
            default {
                if {$x ni $valid} {
                    return -code error "bad feature \"$x\": must be\
                        [join $valid {, }], all or none"
                }
                lappend r $x
            }
        }
    }
    lsort -unique $r
}

proc ::dock::_normAreas {l} {
    variable areas
    set r {}
    foreach a $l {
        switch -- $a {
            all  {lappend r {*}$areas}
            none {}
            default {_checkArea $a; lappend r $a}
        }
    }
    # keep canonical order
    lmap a $areas {if {$a in $r} {set a} else continue}
}

proc ::dock::_normDockOptions {l} {
    set valid {animated allownested allowtabbed forcetabbed verticaltabs groupeddragging}
    foreach o $l {
        if {$o ni $valid} {
            return -code error "bad dock option \"$o\": must be [join $valid {, }]"
        }
    }
    lsort -unique $l
}

proc ::dock::_nbStyle {pos} {
    set name Dock[string toupper $pos].TNotebook
    ttk::style configure $name -tabposition [dict get {n nw s sw w wn e en} $pos]
    return $name
}

proc ::dock::_edgeCursor {edge} {
    if {[tk windowingsystem] eq "win32"} {
        set c {n size_ns s size_ns e size_we w size_we
               nw size_nw_se se size_nw_se ne size_ne_sw sw size_ne_sw}
    } else {
        set c {n sb_v_double_arrow s sb_v_double_arrow
               e sb_h_double_arrow w sb_h_double_arrow
               nw top_left_corner ne top_right_corner
               sw bottom_left_corner se bottom_right_corner}
    }
    if {[dict exists $c $edge]} {return [dict get $c $edge]}
    return ""
}

# A flat "tool button" made from a label, like the buttons of a Qt dock
# title bar.
proc ::dock::_flatButton {path image cmd} {
    label $path -image $image -borderwidth 1 -relief flat -padx 2 -pady 2 \
        -takefocus 0
    bind $path <Enter>           {%W configure -relief raised}
    bind $path <Leave>           {%W configure -relief flat}
    bind $path <ButtonPress-1>   {%W configure -relief sunken}
    bind $path <ButtonRelease-1> [list ::dock::_flatRelease %W %X %Y $cmd]
    return $path
}

# Run a user callback (a command prefix) at global level.  An error in it is
# reported through the background error handler and does not break the
# layout code that called it.
proc ::dock::_callback {cmd args} {
    if {![llength $cmd]} return
    if {[catch {uplevel #0 [list {*}$cmd {*}$args]} msg opts]} {
        set h [interp bgerror {}]
        catch {{*}$h $msg $opts}
    }
}

# Tooltip for title bar buttons
proc ::dock::_tipShow {w text} {
    $w configure -relief raised
    _tipHide $w
    set ::dock::tipId [after 500 [list ::dock::_tipPost $w $text]]
}
proc ::dock::_tipPost {w text} {
    if {![winfo exists $w]} return
    set t .__docktip
    if {![winfo exists $t]} {
        toplevel $t -background #808080 -borderwidth 0
        wm overrideredirect $t 1
        label $t.l -background #ffffe1 -foreground black -padx 4 -pady 1 -justify left
        pack $t.l -padx 1 -pady 1
    }
    $t.l configure -text $text
    wm geometry $t +[expr {[winfo rootx $w] + 8}]+[expr {[winfo rooty $w] + [winfo height $w] + 4}]
    wm deiconify $t
    raise $t
}
proc ::dock::_tipHide {w} {
    if {[winfo exists $w]} {$w configure -relief flat}
    if {[info exists ::dock::tipId]} {after cancel $::dock::tipId}
    if {[winfo exists .__docktip]} {wm withdraw .__docktip}
}

# While a splitter is dragged, every mouse step moves and resizes the panes
# at once.  Windows copies a moved window's old pixels to its new place;
# when those pixels were not drawn yet (redrawing waits until no input is
# pending, so it falls behind during a drag), stale pieces of other widgets
# end up in title bars and stay there.  So after each step everything is
# laid out and drawn before the next step is taken.
set ::dock::sashBusy 0
proc ::dock::_sashDrawn {} {
    if {$::dock::sashBusy} return
    set ::dock::sashBusy 1
    catch {update idletasks}
    set ::dock::sashBusy 0
}

# A strip in the title bar's colour, placed behind it and running far past
# its end.  When the dock grows, Tk resizes the dock first and stretches the
# title bar only later (pack works at idle time); in between the new part of
# the title row would show the dock's own background and flicker while a
# splitter is dragged.  The strip is already there, so the row keeps its
# colour.  Its colour follows the title bar on every resize of the dock, so
# a title command or any other code may recolour the bar freely.
proc ::dock::_titleBack {W} {
    set back $W.__tback
    if {![winfo exists $back]} return
    set bar [$W cget -titlebarwidget]
    if {$bar eq "" || ![winfo exists $bar]} {set bar $W.__title}
    if {![catch {$bar cget -background} bg] && $bg ne ""
            && [$back cget -background] ne $bg} {
        $back configure -background $bg
    }
    # the built-in title buttons are "transparent": they take the bar's
    # colour, unless something gave them a colour of their own
    if {[catch {$bar cget -background} bg] || $bg eq ""} return
    foreach b [winfo children $bar] {
        if {![info exists ::dock::autobg($b)]} continue
        # (one painted together with the bar keeps following it)
        set cur [$b cget -background]
        if {$cur eq $bg} {
            set ::dock::autobg($b) $bg
        } elseif {$cur eq $::dock::autobg($b)} {
            $b configure -background $bg
            set ::dock::autobg($b) $bg
        }
    }
}

# Mark title button B as following the title bar's colour (_titleBack)
proc ::dock::_autoBg {b} {
    set ::dock::autobg($b) [$b cget -background]
    bind $b <Destroy> {+unset -nocomplain ::dock::autobg(%W)}
}

proc ::dock::_flatRelease {w X Y cmd} {
    $w configure -relief flat
    # not [winfo containing]: Tk stops finding windows inside a frame that
    # was once a toplevel (wm manage / wm forget), i.e. a redocked dock
    if {[::dock::_inRect $X $Y [::dock::_rect $w]]} {
        uplevel #0 $cmd
    }
}

proc ::dock::_placeVText {c} {
    $c coords t [expr {[winfo width $c] / 2}] [expr {[winfo height $c] - 4}]
}

proc ::dock::_findDock {w} {
    for {set d $w} {$d ne ""} {set d [winfo parent $d]} {
        if {[_isDock $d]} {return $d}
    }
    return ""
}

proc ::dock::_titleEvent {ev w X Y s} {
    set d [_findDock $w]
    if {$d ne ""} {::$d _titleEvent $ev $X $Y $s}
}

proc ::dock::_borderEvent {ev w x y X Y} {
    if {[_isDock $w]} {::$w _border $ev $x $y $X $Y}
}

proc ::dock::_tabEvent {ev nb x y X Y s} {
    # a docked tab group is a child of the main window; the tab strip of a
    # floating group is a child of a dock widget
    set mw [winfo parent $nb]
    if {[_isDock $mw]} {set mw [winfo parent $mw]}
    if {![_isMain $mw]} return
    switch -- $ev {
        press {
            set i [$nb identify tab $x $y]
            if {$i eq ""} return
            if {[info exists ::dock::gtab($nb)]} {
                # tabs of a floating group: a click (no drag) selects the
                # tab on release; the notebook itself must not switch
                set d [lindex $::dock::gtab($nb) $i]
                ::$mw _dragPress $d $X $Y tab $nb
                set ::dock::gpress [list $nb $d]
                return -code break
            }
            ::$mw _dragPress [lindex [$nb tabs] $i] $X $Y tab $nb
        }
        cancel  {::$mw _dragCancel}
        motion  {::$mw _dragMotion $X $Y $s}
        release {
            set click [expr {[info exists ::dock::gpress] && [lindex $::dock::gpress 0] eq $nb
                             && ![::$mw _dragStarted]}]
            ::$mw _dragRelease $X $Y $s
            if {$click} {::$mw _groupSelect [lindex $::dock::gpress 1]}
            unset -nocomplain ::dock::gpress
        }
        menu    {tk_popup [::$mw createpopupmenu] $X $Y}
    }
}

# ======================================================================
#  Megawidget base class
#
#  Provides option handling (configure / cget with option database
#  support), forwards unknown methods to the hull frame and ties the
#  object's lifetime to the window.
# ======================================================================

oo::class create ::dock::Megawidget {
    variable W Hull Opt Spec Destroying

    method _setup {path spec} {
        set W $path
        set Hull ::dock::hull::$path
        set Spec $spec
        set Destroying 0
        dict for {o d} $Spec {
            lassign $d dbn dbc def
            set v [option get $W $dbn $dbc]
            set Opt($o) [expr {$v eq "" ? $def : $v}]
        }
        bindtags $W [linsert [bindtags $W] 0 ::dock::Destroy]
    }

    destructor {
        set Destroying 1
        if {[info exists W] && [winfo exists $W]} {
            bindtags $W [lsearch -all -inline -not -exact [bindtags $W] ::dock::Destroy]
            destroy $W
        }
    }

    method configure {args} {
        if {[llength $args] == 0} {
            set r {}
            dict for {o d} $Spec {
                lappend r [list $o {*}$d $Opt($o)]
            }
            foreach item [$Hull configure] {
                if {![dict exists $Spec [lindex $item 0]]} {lappend r $item}
            }
            return $r
        }
        if {[llength $args] == 1} {
            set o [lindex $args 0]
            if {[dict exists $Spec $o]} {
                return [list $o {*}[dict get $Spec $o] $Opt($o)]
            }
            return [$Hull configure $o]
        }
        if {[llength $args] % 2} {
            return -code error "value for \"[lindex $args end]\" missing"
        }
        set own {}
        set hullargs {}
        foreach {o v} $args {
            if {[dict exists $Spec $o]} {
                lappend own $o $v
            } else {
                lappend hullargs $o $v
            }
        }
        if {[llength $hullargs]} {
            $Hull configure {*}$hullargs
        }
        foreach {o v} $own {
            set old $Opt($o)
            set Opt($o) $v
            if {[catch {my _cfg $o $old} msg opts]} {
                set Opt($o) $old
                return -options $opts $msg
            }
        }
        return
    }

    method cget {o} {
        if {[dict exists $Spec $o]} {return $Opt($o)}
        $Hull cget $o
    }

    # Option change hook, overridden by subclasses
    method _cfg {o old} {}

    method unknown {m args} {
        tailcall $Hull $m {*}$args
    }
}

proc ::dock::_create {class path hullclass args} {
    frame $path -class $hullclass
    rename ::$path ::dock::hull::$path
    if {[catch {$class create ::$path $path {*}$args} msg opts]} {
        catch {destroy $path}
        return -options $opts $msg
    }
    return $path
}

proc ::dock::dockwidget {path args} {
    _create ::dock::DockWidget $path DockWidget {*}$args
}

proc ::dock::mainwindow {path args} {
    _create ::dock::MainWindow $path MainWindow {*}$args
}

# ======================================================================
#  DockWidget
#
#  Options
#    -title           window title shown in the title bar / tab / wm title
#    -features        list of closable movable floatable verticaltitlebar
#                     (or all / none)
#    -allowedareas    list of left right top bottom (or all / none)
#    -floating        boolean
#    -titlebarwidget  custom title bar widget (child of the dock widget)
#    -titlecommand    command prefix called to customise the title bar:
#                       {*}$cmd dock titlebar event
#                     event is layout (title bar rebuilt: created, features
#                     or -titlecommand changed), title, floating, docked or
#                     location (moved to another dock area).
#                     Empty: the main window's -titlecommand is used.
#    -name            object name used by savestate/restorestate
#
#  Virtual events (event data in %d)
#    <<TopLevelChanged>>      1 when floating, 0 when docked
#    <<DockLocationChanged>>  left/right/top/bottom or "" when not docked
#    <<VisibilityChanged>>    1/0
#    <<FeaturesChanged>>      new feature list
#    <<AllowedAreasChanged>>  new area list
# ======================================================================

oo::class create ::dock::DockWidget {
    superclass ::dock::Megawidget
    variable W Hull Opt Spec Destroying \
        Main Floating Hidden Widget FloatGeom ViewVar TB Content \
        Resize Move SaveMgr Self TitleButtons GroupBar

    constructor {path args} {
        my _setup $path {
            -title          {title Title {}}
            -features       {features Features {closable floatable movable}}
            -allowedareas   {allowedAreas AllowedAreas {left right top bottom}}
            -floating       {floating Floating 0}
            -titlebarwidget {titleBarWidget TitleBarWidget {}}
            -titlecommand   {titleCommand TitleCommand {}}
            -name           {name Name {}}
        }
        ::dock::_init
        set Self [namespace which my]
        set Main ""
        set Floating 0
        set Hidden 0
        set Widget ""
        set FloatGeom ""
        set Resize {}
        set Move {}
        set TitleButtons {}
        set GroupBar ""
        set SaveMgr {}
        set ViewVar ::dock::view($W)
        set $ViewVar 1

        $Hull configure -borderwidth 0 -highlightthickness 0 -relief flat

        set bg  [::dock::_background]
        set tbg [::dock::_shade $bg 0.90]
        set TB [frame $W.__title -borderwidth 0 -highlightthickness 0 -background $tbg]
        label $TB.text -anchor w -padx 4 -pady 2 -borderwidth 0 -background $tbg
        canvas $TB.vtext -background $tbg -highlightthickness 0 -borderwidth 0 \
            -width [expr {max(18, [font metrics TkDefaultFont -linespace] + 4)}] -height 20
        $TB.vtext create text 0 0 -angle 90 -anchor w -tags t -font TkDefaultFont
        bind $TB.vtext <Configure> {::dock::_placeVText %W}
        ::dock::_flatButton $TB.float dock::float [list $Self _floatClicked]
        ::dock::_flatButton $TB.close dock::close [list $Self close]
        $TB.float configure -background $tbg
        $TB.close configure -background $tbg
        ::dock::_autoBg $TB.float
        ::dock::_autoBg $TB.close
        foreach w [list $TB $TB.text $TB.vtext] {
            bindtags $w [linsert [bindtags $w] 1 ::dock::Title]
        }
        set Content [frame $W.__content -borderwidth 0 -highlightthickness 0]
        frame $W.__tback -borderwidth 0 -highlightthickness 0
        bindtags $W [linsert [bindtags $W] 1 ::dock::Border]

        # -floating is applied last, after everything else is in place
        set floatReq ""
        if {[llength $args] % 2 == 0 && [dict exists $args -floating]} {
            set floatReq [::dock::_bool [dict get $args -floating]]
            dict unset args -floating
        }
        my configure {*}$args
        if {$Opt(-name) eq ""} {set Opt(-name) [winfo name $W]}
        set Opt(-features) [::dock::_normFeatures $Opt(-features)]
        set Opt(-allowedareas) [::dock::_normAreas $Opt(-allowedareas)]
        my _layout
        my _updateTitle
        if {$floatReq ne "" && $floatReq} {my setfloating 1}
    }

    destructor {
        if {[::dock::_isMain $Main]} {
            catch {::$Main _unregister $W}
        }
        catch {unset $ViewVar}
        next
    }

    # --- option handling ------------------------------------------------

    method _cfg {o old} {
        switch -- $o {
            -title {
                my _updateTitle
            }
            -features {
                set Opt(-features) [::dock::_normFeatures $Opt(-features)]
                my _layout
                if {$Opt(-features) ne $old} {
                    event generate $W <<FeaturesChanged>> -data $Opt(-features)
                }
            }
            -allowedareas {
                set Opt(-allowedareas) [::dock::_normAreas $Opt(-allowedareas)]
                if {$Opt(-allowedareas) ne $old} {
                    event generate $W <<AllowedAreasChanged>> -data $Opt(-allowedareas)
                }
            }
            -floating {
                set v [::dock::_bool $Opt(-floating)]
                set Opt(-floating) $old
                my setfloating $v
            }
            -titlebarwidget {
                set new $Opt(-titlebarwidget)
                if {$new ne "" && ![winfo exists $new]} {
                    return -code error "bad window path name \"$new\""
                }
                if {$old ne "" && [winfo exists $old]} {
                    pack forget $old
                    bindtags $old [lsearch -all -inline -not -exact [bindtags $old] ::dock::Title]
                }
                if {$new ne "" && "::dock::Title" ni [bindtags $new]} {
                    bindtags $new [linsert [bindtags $new] 1 ::dock::Title]
                }
                my _layout
            }
            -titlecommand {
                my _layout
            }
        }
    }

    method _layout {} {
        foreach s [pack slaves $W] {pack forget $s}
        foreach s [pack slaves $TB] {pack forget $s}
        set vertical [expr {"verticaltitlebar" in $Opt(-features)}]
        set bar $Opt(-titlebarwidget)
        if {$bar eq ""} {
            set bar $TB
            # close, float, then the added buttons from the far end inwards
            set side [expr {$vertical ? "top" : "right"}]
            set pad  [expr {$vertical ? "-pady" : "-padx"}]
            if {[my hasfeature closable]}  {pack $TB.close -side $side $pad 1}
            if {[my hasfeature floatable]} {pack $TB.float -side $side $pad 1}
            foreach name $TitleButtons {pack $TB.b_$name -side $side $pad 1}
            if {$vertical} {
                pack $TB.vtext -side top -fill both -expand 1
            } else {
                pack $TB.text -side left -fill x -expand 1
            }
        }
        # tabs of a floating group (see MainWindow _groupStrips)
        if {$GroupBar ne "" && [winfo exists $GroupBar]} {
            pack $GroupBar -in $W -side bottom -fill x
        }
        if {$vertical} {
            pack $bar -in $W -side left -fill y
            pack $Content -in $W -side left -fill both -expand 1
        } else {
            pack $bar -in $W -side top -fill x
            pack $Content -in $W -side top -fill both -expand 1
        }
        my _placeBack
        my _titleCallback layout
        ::dock::_titleBack $W
    }

    # the strip behind the title bar (see ::dock::_titleBack).  A floating
    # dock has no splitter and a padded frame: there the strip ends with the
    # bar, or it would paint the padding beyond it.
    method _placeBack {} {
        set bar $Opt(-titlebarwidget)
        if {$bar eq "" || ![winfo exists $bar]} {set bar $TB}
        if {$Floating} {
            place $W.__tback -in $bar -x 0 -y 0 -relwidth 1 -relheight 1 -width 0 -height 0
        } elseif {"verticaltitlebar" in $Opt(-features)} {
            place $W.__tback -in $bar -x 0 -y 0 -relwidth 1 -relheight 0 -width 0 -height 20000
        } else {
            place $W.__tback -in $bar -x 0 -y 0 -relheight 1 -relwidth 0 -height 0 -width 20000
        }
        lower $W.__tback
    }

    method _updateTitle {} {
        set t $Opt(-title)
        $TB.text configure -text $t
        $TB.vtext itemconfigure t -text $t
        $TB.vtext configure -height [expr {[font measure TkDefaultFont $t] + 8}]
        if {$Floating} {wm title $W $t}
        if {[::dock::_isMain $Main]} {::$Main _dockTitleChanged $W}
        my _titleCallback title
    }

    # The dock's own -titlecommand, else the main window's
    method _titleCallback {event} {
        set cmd $Opt(-titlecommand)
        if {![llength $cmd] && [::dock::_isMain $Main]} {
            set cmd [::$Main cget -titlecommand]
        }
        set bar [expr {$Opt(-titlebarwidget) ne "" ? $Opt(-titlebarwidget) : $TB}]
        ::dock::_callback $cmd $W $bar $event
        ::dock::_titleBack $W
    }

    # --- title bar customisation ----------------------------------------

    # Add a flat button to the default title bar, next to float/close.
    #   addtitlebutton name ?-image img? ?-text str? ?-command cmd?
    #                       ?-tooltip str?
    # The command is called as {*}$cmd dock.  Returns the button path.
    method addtitlebutton {name args} {
        if {![regexp {^[A-Za-z0-9_]+$} $name]} {
            return -code error "bad button name \"$name\": use letters, digits and _"
        }
        set o [dict merge {-image {} -text {} -command {} -tooltip {}} $args]
        foreach k [dict keys $o] {
            if {$k ni {-image -text -command -tooltip}} {
                return -code error "bad option \"$k\": must be -image, -text, -command or -tooltip"
            }
        }
        set b $TB.b_$name
        if {![winfo exists $b]} {
            ::dock::_flatButton $b {} {}
            lappend TitleButtons $name
        }
        set cmd [dict get $o -command]
        bind $b <ButtonRelease-1> [list ::dock::_flatRelease %W %X %Y \
            [expr {[llength $cmd] ? [list {*}$cmd $W] : {}}]]
        $b configure -image [dict get $o -image] -text [dict get $o -text] \
            -background [$TB cget -background] -font TkSmallCaptionFont
        ::dock::_autoBg $b
        if {[dict get $o -tooltip] ne ""} {
            bind $b <Enter> [list ::dock::_tipShow %W [dict get $o -tooltip]]
            bind $b <Leave> {::dock::_tipHide %W}
            bind $b <ButtonPress-1> {::dock::_tipHide %W; %W configure -relief sunken}
        }
        my _layout
        return $b
    }
    method removetitlebutton {name} {
        set i [lsearch -exact $TitleButtons $name]
        if {$i < 0} return
        set TitleButtons [lreplace $TitleButtons $i $i]
        destroy $TB.b_$name
        my _layout
    }
    method titlebuttons {} {return $TitleButtons}
    method titlebutton {name} {
        if {$name ni $TitleButtons} {return -code error "no title button \"$name\""}
        return $TB.b_$name
    }

    # Make widget w (a label, icon, ... inside the title bar or a custom
    # -titlebarwidget) drag/double-click/right-click like the title bar.
    method titledrag {w} {
        if {"::dock::Title" ni [bindtags $w]} {
            bindtags $w [linsert [bindtags $w] 1 ::dock::Title]
        }
        return $w
    }

    # --- public API -------------------------------------------------------

    # Qt: setWidget() / widget()
    method setwidget {w} {
        if {$w ne "" && ![winfo exists $w]} {
            return -code error "bad window path name \"$w\""
        }
        if {$Widget ne "" && [winfo exists $Widget]} {pack forget $Widget}
        set Widget $w
        if {$w ne ""} {
            pack $w -in $Content -fill both -expand 1
            if {[winfo parent $w] ne $Content} {raise $w}
        }
        return
    }
    method widget {} {return $Widget}
    method childsite {} {return $Content}
    method titlebar {} {return $TB}
    method mainwindow {} {return $Main}

    method features {} {return $Opt(-features)}
    method setfeatures {f} {my configure -features $f}
    method hasfeature {f} {expr {$f in $Opt(-features)}}
    method allowedareas {} {return $Opt(-allowedareas)}
    method setallowedareas {a} {my configure -allowedareas $a}
    method isareaallowed {a} {expr {$a in $Opt(-allowedareas)}}

    method isfloating {} {return $Floating}

    # Qt: setFloating(bool).  geom is an optional WxH+X+Y for the floating
    # window.
    method setfloating {flag {geom ""}} {
        set flag [::dock::_bool $flag]
        if {$flag == $Floating} {
            if {$flag && $geom ne ""} {wm geometry $W $geom}
            return
        }
        if {[::dock::_isMain $Main]} {
            if {$flag} {::$Main _floatDock $W $geom} else {::$Main _redockDock $W}
        } elseif {$flag} {
            my _forgetManager
            my _toToplevel $geom
        } else {
            my _toChild
        }
        return
    }

    method isvisible {} {expr {!$Hidden}}
    method show {} {my setvisible 1}
    method hide {} {my setvisible 0}
    method toggleview {} {my setvisible $Hidden}

    # Qt: close().  Ignored when the dock widget is not closable.
    method close {} {
        if {![my hasfeature closable]} {return 0}
        my setvisible 0
        return 1
    }

    method setvisible {flag} {
        set flag [::dock::_bool $flag]
        set $ViewVar $flag
        if {$flag != $Hidden} return       ;# no change
        set Hidden [expr {!$flag}]
        if {$Floating} {
            if {$flag} {wm deiconify $W; raise $W} else {wm withdraw $W}
        }
        if {[::dock::_isMain $Main]} {::$Main _dockVisibilityChanged $W}
        event generate $W <<VisibilityChanged>> -data $flag
        return
    }

    # Qt: raise() -- make visible, bring its tab to the front / raise window
    method raise {} {
        if {$Hidden} {my show}
        if {$Floating} {
            # a dock in a floating group is shown by selecting its tab
            if {[::dock::_isMain $Main]} {::$Main _groupSelect $W}
            raise $W
        } elseif {[::dock::_isMain $Main]} {
            ::$Main _raiseDock $W
        }
        return
    }

    # Qt: toggleViewAction().  Returns options for [$menu add checkbutton].
    # Like Qt, the action is disabled when the dock widget is not closable
    # (the -state reflects the features at the time of the call).
    method toggleviewaction {} {
        list -label $Opt(-title) -variable $ViewVar \
            -command [list $Self _viewVarChanged] \
            -state [expr {[my hasfeature closable] ? "normal" : "disabled"}]
    }
    method viewvariable {} {return $ViewVar}
    method _viewVarChanged {} {my setvisible [set $ViewVar]}

    method _floatClicked {} {
        if {[my hasfeature floatable]} {my setfloating [expr {!$Floating}]}
    }

    # --- internal API (used by MainWindow) ------------------------------

    method _setMain {m} {
        set old $Main
        set Main $m
        if {$m ne $old && $m ne "" && ![llength $Opt(-titlecommand)]} {my _titleCallback layout}
    }
    method _refreshTitle {} {my _layout}
    # the tab strip of a floating group ("" for none), packed by _layout
    method _setGroupBar {w} {
        set GroupBar $w
        my _layout
    }
    method _locationChanged {} {my _titleCallback location}

    method _setHidden {flag} {
        set Hidden [::dock::_bool $flag]
        set $ViewVar [expr {!$Hidden}]
        if {$Floating} {
            if {$Hidden} {wm withdraw $W} else {wm deiconify $W}
        }
    }

    method _floatStyle {} {
        if {[::dock::_isMain $Main]} {return [::$Main cget -floatstyle]}
        return custom
    }

    method _defaultFloatGeom {} {
        if {$FloatGeom ne ""} {return $FloatGeom}
        if {[winfo ismapped $W]} {
            return [format %dx%d+%d+%d [winfo width $W] [winfo height $W] \
                        [winfo rootx $W] [winfo rooty $W]]
        }
        set w [expr {max(200, [winfo reqwidth $W])}]
        set h [expr {max(150, [winfo reqheight $W])}]
        lassign [winfo pointerxy $W] x y
        format %dx%d+%d+%d $w $h [expr {$x - $w / 2}] [expr {$y - 10}]
    }

    # On X11 an override-redirect window made with 'wm manage' loses the
    # geometry given before it is first mapped, and shows up below the main
    # window instead.  Give the geometry again once it is mapped.  seen is the
    # wrong geometry found the first time: when the window has moved away
    # from it (the user moved it), leave the window alone.
    method _fixGeom {geom seen n} {
        if {!$Floating || $n <= 0} return
        if {![winfo ismapped $W]} {
            after 20 [list catch [list $Self _fixGeom $geom $seen [incr n -1]]]
            return
        }
        set cur [wm geometry $W]
        if {![regexp {^(\d+x\d+)?([+-]-?\d+[+-]-?\d+)$} $geom -> size pos]} return
        regexp {^(\d+x\d+)([+-]-?\d+[+-]-?\d+)$} $cur -> csize cpos
        if {$cpos eq $pos && ($size eq "" || $csize eq $size)} return
        if {$seen ne "" && $cur ne $seen} return
        wm geometry $W $geom
        after 20 [list catch [list $Self _fixGeom $geom $cur [incr n -1]]]
    }

    # Turn the (unmanaged) dock frame into a floating toplevel.
    # fixgeom 0 is for a live drag, which moves the window itself.
    method _toToplevel {geom {fixgeom 1}} {
        if {$Floating} {
            if {$geom ne ""} {wm geometry $W $geom}
            return
        }
        if {$geom eq ""} {set geom [my _defaultFloatGeom]}
        set Floating 1
        set Opt(-floating) 1
        wm manage $W
        wm withdraw $W
        if {[my _floatStyle] eq "custom"} {
            wm overrideredirect $W 1
            $Hull configure -borderwidth 1 -relief solid -padx 3 -pady 3
        } else {
            wm overrideredirect $W 0
            catch {wm attributes $W -toolwindow 1}
            catch {wm attributes $W -type utility}
        }
        wm protocol $W WM_DELETE_WINDOW [list $Self close]
        catch {wm transient $W [winfo toplevel [winfo parent $W]]}
        wm title $W $Opt(-title)
        wm geometry $W $geom
        if {!$Hidden} {
            wm deiconify $W
            raise $W
            if {$fixgeom && [my _floatStyle] eq "custom"
                    && [tk windowingsystem] eq "x11"} {
                after 20 [list catch [list $Self _fixGeom $geom {} 10]]
            }
        }
        my _placeBack
        my _titleCallback floating
        event generate $W <<TopLevelChanged>> -data 1
    }

    # Turn the floating toplevel back into a plain (unmanaged) child frame.
    method _toChild {} {
        if {!$Floating} return
        if {[winfo ismapped $W]} {set FloatGeom [wm geometry $W]}
        set Floating 0
        set Opt(-floating) 0
        wm forget $W
        $Hull configure -borderwidth 0 -relief flat -padx 0 -pady 0 -cursor {}
        if {![::dock::_isMain $Main] && [llength $SaveMgr]} {
            lassign $SaveMgr mgr info
            $mgr configure $W {*}$info
            set SaveMgr {}
        }
        my _placeBack
        my _titleCallback docked
        event generate $W <<TopLevelChanged>> -data 0
    }

    # Standalone use (no main window): remember the geometry manager
    method _forgetManager {} {
        set SaveMgr {}
        switch -- [winfo manager $W] {
            pack  {set SaveMgr [list pack  [pack info $W]];  pack forget $W}
            grid  {set SaveMgr [list grid  [grid info $W]];  grid forget $W}
            place {set SaveMgr [list place [place info $W]]; place forget $W}
        }
    }

    method _titleEvent {ev X Y s} {
        if {[::dock::_isMain $Main]} {
            switch -- $ev {
                press   {::$Main _dragPress $W $X $Y title $TB}
                motion  {::$Main _dragMotion $X $Y $s}
                release {::$Main _dragRelease $X $Y $s}
                cancel  {::$Main _dragCancel}
                double  {
                    ::$Main _dragCancel
                    if {[my hasfeature floatable]} {my setfloating [expr {!$Floating}]}
                }
                menu    {tk_popup [::$Main createpopupmenu] $X $Y}
            }
            return
        }
        # Standalone dock widget: it can only be moved while floating
        switch -- $ev {
            press {
                if {$Floating} {
                    set Move [list [expr {$X - [winfo rootx $W]}] [expr {$Y - [winfo rooty $W]}]]
                }
            }
            motion {
                if {$Floating && [llength $Move]} {
                    lassign $Move ox oy
                    wm geometry $W +[expr {$X - $ox}]+[expr {$Y - $oy}]
                }
            }
            release - cancel {set Move {}}
            double {
                set Move {}
                if {[my hasfeature floatable]} {my setfloating [expr {!$Floating}]}
            }
        }
    }

    # Resizing a frameless floating window by its border
    method _edgeAt {x y} {
        set w [winfo width $W]
        set h [winfo height $W]
        set c 14
        set e ""
        if {$y < $c} {append e n} elseif {$y >= $h - $c} {append e s}
        if {$x < $c} {append e w} elseif {$x >= $w - $c} {append e e}
        return $e
    }

    method _border {ev x y X Y} {
        if {!$Floating || ![wm overrideredirect $W]} {
            if {$ev eq "motion"} {$Hull configure -cursor {}}
            return
        }
        switch -- $ev {
            motion {
                if {![dict size $Resize]} {
                    $Hull configure -cursor [::dock::_edgeCursor [my _edgeAt $x $y]]
                }
            }
            leave {
                if {![dict size $Resize]} {$Hull configure -cursor {}}
            }
            press {
                set e [my _edgeAt $x $y]
                if {$e eq ""} return
                set Resize [dict create edge $e X $X Y $Y geom \
                    [list [winfo rootx $W] [winfo rooty $W] [winfo width $W] [winfo height $W]]]
            }
            drag {
                if {![dict size $Resize]} return
                lassign [dict get $Resize geom] gx gy gw gh
                set dx [expr {$X - [dict get $Resize X]}]
                set dy [expr {$Y - [dict get $Resize Y]}]
                set e [dict get $Resize edge]
                set minw 80
                set minh 50
                if {[string match *e* $e]} {set gw [expr {max($minw, $gw + $dx)}]}
                if {[string match *s* $e]} {set gh [expr {max($minh, $gh + $dy)}]}
                if {[string match *w* $e]} {
                    set nw [expr {max($minw, $gw - $dx)}]
                    set gx [expr {$gx + $gw - $nw}]
                    set gw $nw
                }
                if {[string match *n* $e]} {
                    set nh [expr {max($minh, $gh - $dy)}]
                    set gy [expr {$gy + $gh - $nh}]
                    set gh $nh
                }
                wm geometry $W [format %dx%d+%d+%d $gw $gh $gx $gy]
            }
            release {
                set Resize {}
            }
        }
    }

    export _setMain _setHidden _toToplevel _toChild _titleEvent _border _refreshTitle _locationChanged \
        _setGroupBar
}

# ======================================================================
#  MainWindow
#
#  Options
#    -dockoptions   list of animated allownested allowtabbed forcetabbed
#                   verticaltabs groupeddragging   (as Qt dock options;
#                   default {animated allowtabbed} like Qt)
#    -floatstyle    custom  : frameless floating windows with the dock's own
#                             title bar and a resizable border (default)
#                   native  : window manager decorated tool windows
#    -dragmode      live    : the dock is undocked as soon as the drag starts
#                             and follows the mouse (Qt behaviour, default)
#                   outline : the dock stays until the drop, a preview
#                             rectangle follows the mouse
#    -minsize       minimum pane size in pixels (default 40)
#    -sashwidth     splitter width (default 5)
#    -previewcolor  colour of the drop preview rubber band
#    -sashcolor     splitter colour (default: the window background)
#    -sashrelief    splitter relief (default flat)
#    -sashcommand   command prefix called for every splitter (panedwindow)
#                   each time the layout is rebuilt:
#                     {*}$cmd mainwindow panedwindow orient where
#                   where is the dock area (left right top bottom) for a
#                   splitter inside a dock area, or "main" for the ones
#                   between the dock areas and the central widget.
#    -titlecommand  default -titlecommand for dock widgets that have none
#
#  Virtual events
#    <<TabifiedDockWidgetActivated>>   %d = dock widget
# ======================================================================

oo::class create ::dock::MainWindow {
    superclass ::dock::Megawidget
    variable W Hull Opt Spec Destroying \
        Self Central Docks Area Node Size NodeSeq WSeq \
        LeafWidget KeyWidget BuiltWidgets Corner TabPos Drag \
        DockSize LastArea Loc PendingId Frozen ExtraOf Sashes \
        Groups GSeq Anim Strips Dead

    constructor {path args} {
        my _setup $path {
            -dockoptions  {dockOptions DockOptions {allowtabbed animated}}
            -floatstyle   {floatStyle FloatStyle custom}
            -dragmode     {dragMode DragMode live}
            -minsize      {minSize MinSize 40}
            -sashwidth    {sashWidth SashWidth 5}
            -previewcolor {previewColor PreviewColor #3d8ee8}
            -sashcolor    {sashColor SashColor {}}
            -sashrelief   {sashRelief SashRelief flat}
            -sashcommand  {sashCommand SashCommand {}}
            -titlecommand {titleCommand TitleCommand {}}
        }
        ::dock::_init
        set Self [namespace which my]
        array set Area   {left {} right {} top {} bottom {}}
        array set TabPos {left s right s top s bottom s}
        array set Corner {topleft top topright top bottomleft bottom bottomright bottom}
        array set Node {}
        array set Size {}
        array set DockSize {}
        array set LastArea {}
        array set Loc {}
        set NodeSeq 0
        set WSeq 0
        set LeafWidget {}
        set KeyWidget {}
        set BuiltWidgets {}
        set Drag {}
        set Central ""
        set Docks {}
        set PendingId ""
        set ExtraOf {}
        set Sashes {}
        set Frozen 0
        set Groups {}
        set GSeq 0
        set Anim {}
        set Strips {}
        set Dead {}
        $Hull configure -borderwidth 0 -highlightthickness 0
        my configure {*}$args
        set Opt(-dockoptions) [::dock::_normDockOptions $Opt(-dockoptions)]
        my _rebuild
    }

    destructor {
        set Destroying 1
        if {$PendingId ne ""} {after cancel $PendingId}
        foreach k {preview land} {if {[dict exists $Anim $k]} {after cancel [dict get $Anim $k]}}
        foreach d $Docks {
            if {[::dock::_isDock $d]} {catch {::$d _setMain ""}}
        }
        next
    }

    method _cfg {o old} {
        switch -- $o {
            -dockoptions {
                set Opt(-dockoptions) [::dock::_normDockOptions $Opt(-dockoptions)]
                my _snapshotSizes
                my _rebuild
            }
            -floatstyle {
                if {$Opt(-floatstyle) ni {custom native}} {
                    return -code error "bad float style \"$Opt(-floatstyle)\": must be custom or native"
                }
            }
            -dragmode {
                if {$Opt(-dragmode) ni {live outline}} {
                    return -code error "bad drag mode \"$Opt(-dragmode)\": must be live or outline"
                }
            }
            -minsize - -sashwidth {
                if {![string is integer -strict $Opt($o)] || $Opt($o) < 0} {
                    return -code error "expected non-negative integer but got \"$Opt($o)\""
                }
                my _snapshotSizes
                my _rebuild
            }
            -sashcolor - -sashrelief - -sashcommand {
                if {$o eq "-sashrelief" &&
                    $Opt(-sashrelief) ni {flat raised sunken groove ridge solid}} {
                    set v $Opt(-sashrelief)
                    set Opt(-sashrelief) $old
                    return -code error "bad relief \"$v\": must be flat, groove, raised, ridge, solid, or sunken"
                }
                if {$o eq "-sashcolor" && $Opt(-sashcolor) ne "" &&
                    [catch {winfo rgb $W $Opt(-sashcolor)}]} {
                    set v $Opt(-sashcolor)
                    set Opt(-sashcolor) $old
                    return -code error "unknown color name \"$v\""
                }
                my _styleSashes
            }
            -titlecommand {
                foreach d $Docks {
                    if {[::dock::_isDock $d]} {::$d _refreshTitle}
                }
            }
        }
    }

    method _opt {name} {expr {$name in $Opt(-dockoptions)}}

    # ==================================================================
    #  Public API
    # ==================================================================

    # Qt: setCentralWidget() / centralWidget()
    method setcentralwidget {w} {
        if {$w ne ""} {
            if {![winfo exists $w]} {return -code error "bad window path name \"$w\""}
            my _checkChild $w
        }
        my _snapshotSizes
        set Central $w
        my _rebuild
        return
    }
    method centralwidget {} {return $Central}

    # Qt: addDockWidget(area, dock, orientation)
    method adddockwidget {area dock {orient ""}} {
        ::dock::_checkArea $area
        my _checkDock $dock
        set orient [expr {$orient eq "" ? [my _natural $area] : [::dock::_checkOrient $orient]}]
        my _snapshotSizes
        my _register $dock
        my _detach $dock
        my _groupRemove $dock
        if {[$dock isfloating]} {$dock _toChild}
        my _addToArea $area $dock $orient 1
        my _rebuild
        return
    }

    # Qt: splitDockWidget(first, second, orientation)
    method splitdockwidget {first second orient} {
        my _checkDock $first
        my _checkDock $second
        set orient [::dock::_checkOrient $orient]
        if {$first eq $second} {return -code error "cannot split a dock widget with itself"}
        if {[my _leafOf $first] eq ""} {return -code error "\"$first\" is not in the layout of $W"}
        my _snapshotSizes
        my _register $second
        if {[$second isfloating]} {$second _toChild}
        my _detach $second
        set g [my _leafOf $first]
        if {[llength [dict get $Node($g) docks]] > 1} {
            # Qt: "If first is in a tabbed docked area, second will be added
            # as a new tab, not as a neighbor of first."
            my _tabInto $g $second
            dict set Node($g) current $first
        } else {
            my _splitLeaf $g $second [expr {$orient eq "horizontal" ? "right" : "bottom"}]
        }
        my _rebuild
        return
    }

    # Qt: tabifyDockWidget(first, second)
    method tabifydockwidget {first second} {
        my _checkDock $first
        my _checkDock $second
        if {$first eq $second} return
        if {[my _leafOf $first] eq ""} {return -code error "\"$first\" is not in the layout of $W"}
        my _snapshotSizes
        my _register $second
        if {[$second isfloating]} {$second _toChild}
        my _detach $second
        my _tabInto [my _leafOf $first] $second
        my _rebuild
        return
    }

    # Qt: tabifiedDockWidgets(dock)
    method tabifieddockwidgets {dock} {
        # Qt leaves out floating and closed docks (their places are kept)
        set l [my _leafOf $dock]
        if {$l eq "" || ![my _shown $dock]} {return {}}
        lmap d [dict get $Node($l) docks] {
            if {$d ne $dock && [my _shown $d]} {set d} else continue
        }
    }

    # Qt: removeDockWidget(dock) -- remove from the layout and hide it
    method removedockwidget {dock} {
        my _checkDock $dock
        if {$dock ni $Docks} return
        my _snapshotSizes
        my _groupRemove $dock
        my _detach $dock
        $dock _setHidden 1
        my _rebuild
        return
    }

    # Qt: restoreDockWidget(dock) -- put it back where it was (placeholder)
    method restoredockwidget {dock} {
        my _checkDock $dock
        if {[my _leafOf $dock] eq ""} {return 0}
        my _snapshotSizes
        my _groupRemove $dock
        if {[$dock isfloating]} {$dock _toChild}
        $dock _setHidden 0
        my _rebuild
        return 1
    }

    # Qt: dockWidgetArea(dock).  "" when floating or not in the layout.
    method dockwidgetarea {dock} {
        if {![::dock::_isDock $dock] || [$dock isfloating]} {return ""}
        set l [my _leafOf $dock]
        if {$l eq ""} {return ""}
        lindex [my _parentOf $l] 1
    }

    method dockwidgets {} {
        lmap d $Docks {if {[winfo exists $d]} {set d} else continue}
    }

    # Qt: setCorner(corner, area) / corner(corner)
    method setcorner {corner area} {
        set map {topleft {top left} topright {top right}
                 bottomleft {bottom left} bottomright {bottom right}}
        if {![dict exists $map $corner]} {
            return -code error "bad corner \"$corner\": must be topleft, topright, bottomleft or bottomright"
        }
        if {$area ni [dict get $map $corner]} {
            return -code error "bad area \"$area\" for corner $corner: must be [join [dict get $map $corner] { or }]"
        }
        my _snapshotSizes
        set Corner($corner) $area
        my _rebuild
        return
    }
    method corner {corner} {return $Corner($corner)}

    # Qt: setTabPosition(areas, position) / tabPosition(area)
    method settabposition {areas pos} {
        set pos [string map {north n south s west w east e} $pos]
        if {$pos ni {n s w e}} {
            return -code error "bad tab position \"$pos\": must be north, south, west or east"
        }
        foreach a [::dock::_normAreas $areas] {set TabPos($a) $pos}
        my _snapshotSizes
        my _rebuild
        return
    }
    method tabposition {area} {
        ::dock::_checkArea $area
        dict get {n north s south w west e east} $TabPos($area)
    }

    method setdocknestingenabled {flag} {
        set o [lsearch -all -inline -not -exact $Opt(-dockoptions) allownested]
        if {[::dock::_bool $flag]} {lappend o allownested}
        my configure -dockoptions $o
    }
    method isdocknestingenabled {} {my _opt allownested}

    # Qt: resizeDocks(docks, sizes, orientation)
    method resizedocks {docks sizes orient} {
        set orient [::dock::_checkOrient $orient]
        if {[llength $docks] != [llength $sizes]} {
            return -code error "docks and sizes must have the same length"
        }
        my _snapshotSizes
        set i [expr {$orient eq "horizontal" ? 0 : 1}]
        foreach d $docks s $sizes {
            set n [my _leafOf $d]
            if {$n eq ""} continue
            my _setExtent $n $i $s
            # Walk up while the parents stack their children across the
            # requested direction: those siblings share the same extent.
            while 1 {
                set p [lindex [my _parentOf $n] 0]
                if {$p eq "" || [dict get $Node($p) orient] eq $orient} break
                foreach c [dict get $Node($p) children] {
                    if {$c ne $n} {my _setExtent $c $i $s}
                }
                set n $p
            }
        }
        my _rebuild
        return
    }

    # Qt: createPopupMenu() -- check entries to show/hide every dock widget
    method createpopupmenu {} {
        set m $W.__popup
        destroy $m
        menu $m -tearoff 0
        foreach d [my dockwidgets] {
            $m add checkbutton {*}[$d toggleviewaction]
        }
        return $m
    }

    # Qt: saveState(version)
    method savestate {{version 0}} {
        my _snapshotSizes
        set areas {}
        foreach a $::dock::areas {dict set areas $a [my _ser $Area($a)]}
        set docks {}
        foreach d [my dockwidgets] {
            set e [dict create floating [$d isfloating] visible [$d isvisible]]
            if {[$d isfloating]} {dict set e geometry [wm geometry [my _groupShown $d]]}
            dict set docks [$d cget -name] $e
        }
        # floating groups: {names current}
        set groups {}
        dict for {g e} $Groups {
            lappend groups [list [lmap d [dict get $e docks] {$d cget -name}] \
                                [[dict get $e current] cget -name]]
        }
        dict create format dockwidget-1 version $version \
            corners [array get Corner] tabpos [array get TabPos] \
            areas $areas docks $docks groups $groups
    }

    # Qt: restoreState(state, version).  Returns 1 on success.
    method restorestate {state {version 0}} {
        if {[catch {dict get $state format} f] || $f ne "dockwidget-1"} {return 0}
        if {![dict exists $state version] || [dict get $state version] ne $version} {return 0}
        set byName {}
        foreach d [my dockwidgets] {
            dict set byName [$d cget -name] $d
            set prev($d) [my dockwidgetarea $d]
        }
        foreach g [dict keys $Groups] {my _groupDissolve $g 1}
        my _teardown
        array unset Node
        array unset Size
        foreach a $::dock::areas {set Area($a) ""}
        if {[dict exists $state corners]} {array set Corner [dict get $state corners]}
        if {[dict exists $state tabpos]}  {array set TabPos [dict get $state tabpos]}
        set placed {}
        dict for {a tree} [dict get $state areas] {
            if {$a ni $::dock::areas} continue
            set Area($a) [my _deser $tree $byName placed]
        }
        my _normalizeAll
        set dstates [dict get $state docks]
        foreach d [my dockwidgets] {
            set n [$d cget -name]
            set e [expr {[dict exists $dstates $n] ? [dict get $dstates $n] : {}}]
            if {[dict exists $e visible]} {$d _setHidden [expr {![dict get $e visible]}]}
            if {[dict exists $e floating] && [dict get $e floating]} {
                set g [expr {[dict exists $e geometry] ? [dict get $e geometry] : ""}]
                $d _toToplevel $g
                if {$g ne ""} {wm geometry $d $g}
            } else {
                if {[$d isfloating] && [dict size $e]} {$d _toChild}
                if {$d ni $placed && ![$d isfloating]} {
                    # not part of the saved layout: keep it in its old area
                    set a $prev($d)
                    if {$a eq ""} {set a [my _fallbackArea $d]}
                    my _addToArea $a $d [my _natural $a] 1
                }
            }
        }
        if {[dict exists $state groups]} {
            foreach grp [dict get $state groups] {
                lassign $grp names cur
                set ds {}
                foreach n $names {
                    if {[dict exists $byName $n]} {
                        set d [dict get $byName $n]
                        if {[$d isfloating] && [$d isvisible]} {lappend ds $d}
                    }
                }
                if {[llength $ds] < 2} continue
                set c [expr {[dict exists $byName $cur] ? [dict get $byName $cur] : ""}]
                if {$c ni $ds} {set c [lindex $ds 0]}
                my _groupJoin $ds $c
            }
        }
        my _build
        my _notifyLocations
        return 1
    }

    # Debugging help: textual dump of the layout model
    method dumplayout {} {
        set out {}
        foreach a $::dock::areas {lappend out "$a: [my _dump $Area($a)]"}
        join $out \n
    }

    # Structured layout model: dict area -> tree of
    #   {tabs {names...} current} | {split orient {children...}}
    method layout {} {
        set r {}
        foreach a $::dock::areas {dict set r $a [my _ser $Area($a) 0]}
        return $r
    }

    # ==================================================================
    #  Model
    # ==================================================================

    method _checkDock {d} {
        if {![::dock::_isDock $d]} {return -code error "\"$d\" is not a dock widget"}
        my _checkChild $d
    }

    method _checkChild {w} {
        set p [winfo parent $w]
        if {$p ne $W && ![string match $p.* $W] && $p ne "."} {
            return -code error "\"$w\" must be a child of $W"
        }
    }

    method _register {dock} {
        if {$dock ni $Docks} {
            lappend Docks $dock
            $dock _setMain $W
        }
    }

    method _natural {area} {expr {$area in {left right} ? "vertical" : "horizontal"}}
    method _perp {area} {expr {$area in {left right} ? "horizontal" : "vertical"}}

    method _newTabs {docks} {
        set id n[incr NodeSeq]
        set Node($id) [dict create type tabs docks $docks current [lindex $docks 0]]
        return $id
    }

    method _newSplit {orient children} {
        set id n[incr NodeSeq]
        set Node($id) [dict create type split orient $orient children $children]
        return $id
    }

    method _unsetNode {id} {
        unset -nocomplain Node($id) Size($id)
    }

    method _leafOf {dock} {
        foreach id [array names Node] {
            if {[dict get $Node($id) type] eq "tabs" && $dock in [dict get $Node($id) docks]} {
                return $id
            }
        }
        return ""
    }

    # Returns {parentId area}; parentId is "" for an area root.
    method _parentOf {id} {
        foreach a $::dock::areas {
            if {$Area($a) eq ""} continue
            if {$Area($a) eq $id} {return [list "" $a]}
            set p [my _findParent $Area($a) $id]
            if {$p ne ""} {return [list $p $a]}
        }
        return {}
    }

    method _findParent {root id} {
        if {[dict get $Node($root) type] ne "split"} {return ""}
        foreach c [dict get $Node($root) children] {
            if {$c eq $id} {return $root}
            set p [my _findParent $c $id]
            if {$p ne ""} {return $p}
        }
        return ""
    }

    method _leaves {id} {
        if {$id eq ""} {return {}}
        if {[dict get $Node($id) type] eq "tabs"} {return [list $id]}
        set r {}
        foreach c [dict get $Node($id) children] {lappend r {*}[my _leaves $c]}
        return $r
    }

    method _detach {dock} {
        set leaf [my _leafOf $dock]
        if {$leaf eq ""} return
        set ds [lsearch -all -inline -not -exact [dict get $Node($leaf) docks] $dock]
        dict set Node($leaf) docks $ds
        if {[dict get $Node($leaf) current] eq $dock} {
            dict set Node($leaf) current [lindex $ds 0]
        }
        if {![llength $ds]} {my _normalizeAll}
    }

    method _normalizeAll {} {
        foreach a $::dock::areas {
            if {$Area($a) ne ""} {set Area($a) [my _normalize $Area($a)]}
        }
    }

    # Remove empty nodes, collapse single child splits and merge nested
    # splits that have the same orientation.
    method _normalize {id} {
        set n $Node($id)
        if {[dict get $n type] eq "tabs"} {
            if {![llength [dict get $n docks]]} {
                my _unsetNode $id
                return ""
            }
            return $id
        }
        set orient [dict get $n orient]
        set kids {}
        foreach c [dict get $n children] {
            set c [my _normalize $c]
            if {$c eq ""} continue
            if {[dict get $Node($c) type] eq "split" && [dict get $Node($c) orient] eq $orient} {
                lappend kids {*}[dict get $Node($c) children]
                my _unsetNode $c
            } else {
                lappend kids $c
            }
        }
        switch [llength $kids] {
            0 {my _unsetNode $id; return ""}
            1 {my _unsetNode $id; return [lindex $kids 0]}
        }
        dict set Node($id) children $kids
        return $id
    }

    method _initialSize {dock {cap 1}} {
        if {[winfo ismapped $dock] && [winfo width $dock] > 1} {
            set s [list [winfo width $dock] [winfo height $dock]]
        } elseif {[info exists DockSize($dock)]} {
            set s $DockSize($dock)
        } else {
            set s [list [expr {max(150, [winfo reqwidth $dock])}] \
                        [expr {max(100, [winfo reqheight $dock])}]]
        }
        lassign $s w h
        if {$cap && [winfo ismapped $W] && [winfo width $W] > 1} {
            set w [expr {min($w, max(60, [winfo width $W] / 3))}]
            set h [expr {min($h, max(60, [winfo height $W] / 3))}]
        }
        list $w $h
    }

    method _newLeaf {dock} {
        set id [my _newTabs [list $dock]]
        set Size($id) [my _initialSize $dock]
        return $id
    }

    method _fallbackArea {dock} {
        if {[info exists LastArea($dock)] && [$dock isareaallowed $LastArea($dock)]} {
            return $LastArea($dock)
        }
        set a [lindex [$dock allowedareas] 0]
        expr {$a eq "" ? "left" : $a}
    }

    # Extent (i = 0 width, 1 height) of a model node computed from the sizes
    # of its visible leaves: sum along a split, max across it.
    #   all: also count closed/floating docks (whose place is kept)
    # A split that shows anything also counts the places of its hidden
    # children along the split, as their visible neighbours cover them.
    method _extent {id i {all 0}} {
        set n $Node($id)
        if {[dict get $n type] eq "tabs"} {
            set vis $all
            foreach d [dict get $n docks] {if {[my _shown $d]} {set vis 1; break}}
            if {!$vis || ![info exists Size($id)]} {return ""}
            return [lindex $Size($id) $i]
        }
        set o [dict get $n orient]
        set along [expr {($o eq "horizontal") == ($i == 0)}]
        set l {}
        set any $all
        foreach c [dict get $n children] {
            set e [my _extent $c $i]
            if {$e ne ""} {set any 1}
            if {$along || $all} {set e [my _extent $c $i 1]}
            if {$e ne ""} {lappend l $e}
        }
        if {!$any} {return ""}
        my _combine $o $i $l
    }

    method _combine {orient i l} {
        if {![llength $l]} {return ""}
        if {($orient eq "horizontal") == ($i == 0)} {
            return [expr {[tcl::mathop::+ {*}$l] + $Opt(-sashwidth) * ([llength $l] - 1)}]
        }
        tcl::mathfunc::max {*}$l
    }

    # Same as _extent, for a layout item of the build tree
    method _itemSize {item i} {
        set x [expr {[dict exists $item ex$i] ? [dict get $item ex$i] : 0}]
        switch -- [dict get $item kind] {
            leaf {return ""}
            tabs {
                set id [dict get $item id]
                if {[info exists Size($id)]} {return [expr {[lindex $Size($id) $i] + $x}]}
                return ""
            }
        }
        set l [lmap c [dict get $item items] {
            set e [my _itemSize $c $i]
            if {$e eq ""} continue
            set e
        }]
        set s [my _combine [dict get $item orient] $i $l]
        if {$s ne ""} {incr s $x}
        return $s
    }

    # Give node id the extent s in direction i
    method _setExtent {id i s} {
        set n $Node($id)
        if {[dict get $n type] eq "tabs"} {
            if {![info exists Size($id)]} {set Size($id) [list $s $s]}
            lset Size($id) $i $s
            return
        }
        set kids [dict get $n children]
        if {([dict get $n orient] eq "horizontal") == ($i == 0)} {
            set total 0
            foreach c $kids {
                set e [my _extent $c $i]
                if {$e ne ""} {incr total $e}
            }
            foreach c $kids {
                set e [my _extent $c $i]
                if {$total <= 0 || $e eq ""} {
                    set v [expr {$s / [llength $kids]}]
                } else {
                    set v [expr {max(1, round(double($e) * $s / $total))}]
                }
                my _setExtent $c $i $v
            }
        } else {
            foreach c $kids {my _setExtent $c $i $s}
        }
    }

    # Put dock into area along orient, at the end or at the start.
    method _addToArea {area dock orient atEnd} {
        set root $Area($area)
        if {$root ne "" && [my _opt forcetabbed]} {
            set first [lindex [my _leaves $root] 0]
            my _tabInto $first $dock
            return $first
        }
        set leaf [my _newLeaf $dock]
        if {$root eq ""} {
            set Area($area) $leaf
            return $leaf
        }
        # Stacking along the split: the new dock takes the thickness of the
        # row/column it joins, so the area does not change its thickness.
        # (A perpendicular insert adds a new row/column and makes the area
        # thicker by the dock's size; removing it later shrinks it again,
        # because area sizes are always computed from their contents.)
        set j [expr {$orient eq "horizontal" ? 1 : 0}]
        set t [my _extent $root $j]
        if {$t ne ""} {lset Size($leaf) $j $t}
        if {[dict get $Node($root) type] eq "split" && [dict get $Node($root) orient] eq $orient} {
            set ch [dict get $Node($root) children]
            dict set Node($root) children [expr {$atEnd ? [linsert $ch end $leaf] : [linsert $ch 0 $leaf]}]
        } else {
            set Area($area) [my _newSplit $orient \
                [expr {$atEnd ? [list $root $leaf] : [list $leaf $root]}]]
        }
        return $leaf
    }

    # where: outer (main window edge), inner (central widget side) or end
    method _insertAtArea {dock area where} {
        if {$where eq "end" || ![my _opt allownested] || $Area($area) eq ""} {
            return [my _addToArea $area $dock [my _natural $area] 1]
        }
        set innerAtEnd [expr {$area in {left top}}]
        set atEnd [expr {$where eq "inner" ? $innerAtEnd : !$innerAtEnd}]
        my _addToArea $area $dock [my _perp $area] $atEnd
    }

    # Split leaf g, putting dock on the given side of it.
    #   mode half: g's space is divided between the two (splitDockWidget)
    #   mode own:  dropped by the user (Qt's gap insertion): the dock keeps
    #              its own size; inside a split of the same orientation it
    #              takes that space from g, otherwise the area grows.
    # The user drops a dock into split p, judging by what is on screen.
    # Space that hidden (closed/floating) children of p lend to their
    # neighbours becomes those neighbours' own: their sizes take it in and
    # the hidden children stop lending it (else the next build would lend
    # it a second time and the row would not match the drop preview).  A
    # hidden child that comes back then gets its place from all its
    # siblings in proportion, not only from the one that borrowed it.
    method _absorbLent {p i} {
        foreach c [dict get $Node($p) children] {
            if {[dict exists $ExtraOf $c $i] && [info exists Size($c)]} {
                lset Size($c) $i [expr {[lindex $Size($c) $i] + [dict get $ExtraOf $c $i]}]
                dict unset ExtraOf $c $i
            }
            if {![dict size [my _nodeItem $c ""]]} {dict set Node($c) absorbed 1}
        }
    }

    # Current on-screen extent of node g in direction i, or 0
    method _seenExtent {g i} {
        if {![dict exists $KeyWidget $g]} {return 0}
        set gw [dict get $KeyWidget $g]
        if {![winfo exists $gw] || ![winfo ismapped $gw] || [winfo width $gw] <= 1} {return 0}
        expr {$i == 0 ? [winfo width $gw] : [winfo height $gw]}
    }

    method _splitLeaf {g dock side {mode half}} {
        set orient [expr {$side in {left right} ? "horizontal" : "vertical"}]
        set after  [expr {$side in {right bottom}}]
        set i      [expr {$orient eq "horizontal" ? 0 : 1}]
        set j      [expr {1 - $i}]
        set own [lindex [my _initialSize $dock 0] $i]
        set leaf [my _newLeaf $dock]
        set full {}
        lassign [my _parentOf $g] p area
        if {[info exists Size($g)]} {
            set full $Size($g)
            if {$mode eq "half"} {
                set half [expr {max(1, [lindex $full $i] / 2)}]
                lset Size($g) $i $half
                set Size($leaf) $Size($g)
            } else {
                lset Size($leaf) $j [lindex $full $j]
                lset Size($leaf) $i $own
                set same [expr {$p ne "" && [dict get $Node($p) orient] eq $orient}]
                if {$same} {
                    # divide what the user sees: g may be showing space lent
                    # to it by a hidden or floating neighbour, which its
                    # stored size leaves out
                    set seen [my _seenExtent $g $i]
                    if {$seen > [lindex $full $i]} {lset full $i $seen}
                    # the space comes from g alone, so take at most half of
                    # it: a big dock dropped next to a small one must not
                    # squeeze it to its minimum (it would stay that small
                    # after the dock is moved away again)
                    set avail [expr {[lindex $full $i] - $Opt(-sashwidth)}]
                    set own [expr {max(1, min($own, $avail / 2))}]
                    lset Size($leaf) $i $own
                    my _absorbLent $p $i
                    set rest [expr {[lindex $full $i] - $own - $Opt(-sashwidth)}]
                    set rest [expr {max($Opt(-minsize), $rest)}]
                    lset Size($g) $i $rest
                    if {$rest + $Opt(-sashwidth) + $own > [lindex $full $i]} {
                        lset Size($leaf) $i [expr {max($Opt(-minsize), [lindex $full $i] - $rest - $Opt(-sashwidth))}]
                    }
                }
            }
        }
        if {$p ne "" && [dict get $Node($p) orient] eq $orient} {
            set ch [dict get $Node($p) children]
            set k [lsearch -exact $ch $g]
            if {$after} {incr k}
            dict set Node($p) children [linsert $ch $k $leaf]
        } else {
            set s [my _newSplit $orient [expr {$after ? [list $g $leaf] : [list $leaf $g]}]]
            if {[llength $full]} {set Size($s) $full}
            if {$p eq ""} {
                set Area($area) $s
            } else {
                set ch [dict get $Node($p) children]
                set k [lsearch -exact $ch $g]
                dict set Node($p) children [lreplace $ch $k $k $s]
            }
        }
        return $leaf
    }

    method _tabInto {g dock {index end}} {
        dict set Node($g) docks [linsert [dict get $Node($g) docks] $index $dock]
        dict set Node($g) current $dock
    }

    method _shown {d} {
        expr {[winfo exists $d] && [$d isvisible] && ![$d isfloating]}
    }

    method _ser {id {withSize 1}} {
        if {$id eq ""} {return {}}
        set n $Node($id)
        set sz [expr {$withSize && [info exists Size($id)] ? $Size($id) : {}}]
        if {[dict get $n type] eq "tabs"} {
            set cur [dict get $n current]
            set r [list tabs [lmap d [dict get $n docks] {$d cget -name}] \
                       [expr {[::dock::_isDock $cur] ? [$cur cget -name] : ""}]]
        } else {
            set r [list split [dict get $n orient] \
                       [lmap c [dict get $n children] {my _ser $c $withSize}]]
        }
        if {$withSize} {lappend r $sz}
        return $r
    }

    method _deser {item byName placedVar} {
        upvar 1 $placedVar placed
        set type [lindex $item 0]
        if {$type eq "tabs"} {
            lassign $item - names cur sz
            set docks {}
            foreach n $names {
                if {[dict exists $byName $n]} {
                    set d [dict get $byName $n]
                    if {$d ni $placed} {lappend docks $d; lappend placed $d}
                }
            }
            if {![llength $docks]} {return ""}
            set id [my _newTabs $docks]
            if {[dict exists $byName $cur] && [dict get $byName $cur] in $docks} {
                dict set Node($id) current [dict get $byName $cur]
            }
        } elseif {$type eq "split"} {
            lassign $item - orient kids sz
            set ch {}
            foreach k $kids {
                set c [my _deser $k $byName placed]
                if {$c ne ""} {lappend ch $c}
            }
            if {![llength $ch]} {return ""}
            set id [my _newSplit [::dock::_checkOrient $orient] $ch]
        } else {
            return ""
        }
        if {[llength $sz] == 2} {set Size($id) $sz}
        return $id
    }

    method _dump {id} {
        if {$id eq ""} {return -}
        set n $Node($id)
        if {[dict get $n type] eq "tabs"} {
            return "tabs([join [lmap d [dict get $n docks] {winfo name $d}] ,])"
        }
        set o [expr {[dict get $n orient] eq "horizontal" ? "H" : "V"}]
        return "$o\([join [lmap c [dict get $n children] {my _dump $c}] ,])"
    }

    # ==================================================================
    #  Building the widget hierarchy from the model
    # ==================================================================

    # Remember the current pane sizes.  A size that is still exactly what
    # the last build produced was not changed by the user (it may only have
    # grown because a neighbour was hidden or floated), so the intended size
    # is kept; that way a re-docked or re-shown widget gets its old place.
    method _snapshotSizes {} {
        # While a docked widget is being dragged live, its neighbours fill
        # the gap it left; those sizes must not be remembered.
        if {$Frozen} return
        dict for {key w} $KeyWidget {
            if {![winfo exists $w] || ![winfo ismapped $w] || [winfo width $w] <= 1} continue
            if {[::dock::_isDock $w] && [$w isfloating]} continue
            set cur [list [winfo width $w] [winfo height $w]]
            # space lent to it by a closed/floating neighbour is not its own
            # The build asked for own+e; Tk may have given more or less
            # (window resized, too little room), so split what it really
            # has in that ratio instead of taking e off, which could leave
            # next to nothing.
            if {[dict exists $ExtraOf $key]} {
                dict for {i e} [dict get $ExtraOf $key] {
                    set c [lindex $cur $i]
                    if {[info exists Size($key)] && [lindex $Size($key) $i] > 0} {
                        set own [lindex $Size($key) $i]
                        set v [expr {round(double($c) * $own / ($own + $e))}]
                    } else {
                        set v [expr {$c - $e}]
                    }
                    lset cur $i [expr {max(min($Opt(-minsize), $c), $v)}]
                }
            }
            set Size($key) $cur
        }
        foreach d $Docks {
            if {[winfo exists $d] && ![$d isfloating] && [winfo ismapped $d] && [winfo width $d] > 1} {
                set DockSize($d) [list [winfo width $d] [winfo height $d]]
            }
        }
    }

    method _rebuild {} {
        if {$Destroying || ![winfo exists $W]} return
        my _teardown
        my _build
        my _notifyLocations
    }

    method _scheduleRebuild {} {
        if {$PendingId eq ""} {
            set PendingId [after idle [list $Self _doPending]]
        }
    }
    method _doPending {} {
        set PendingId ""
        my _snapshotSizes
        my _rebuild
    }

    method _teardown {} {
        foreach s [pack slaves $W] {pack forget $s}
        foreach w $BuiltWidgets {
            if {[winfo exists $w]} {destroy $w}
        }
        set BuiltWidgets {}
        set LeafWidget {}
        set KeyWidget {}
        set ExtraOf {}
        set Sashes {}
    }

    method _build {} {
        set root [my _layoutTree]
        if {![dict size $root]} return
        set w [my _buildItem $root]
        pack $w -in $W -fill both -expand 1
        my _raiseAll $w
        my _styleSashes
    }

    # Apply -sashcolor/-sashrelief, then let -sashcommand customise each
    # splitter (they are recreated on every rebuild).
    method _styleSashes {} {
        set bg [expr {$Opt(-sashcolor) ne "" ? $Opt(-sashcolor) : [::dock::_background]}]
        foreach {pw o where} $Sashes {
            if {![winfo exists $pw]} continue
            $pw configure -background $bg -sashrelief $Opt(-sashrelief)
            ::dock::_callback $Opt(-sashcommand) $W $pw $o $where
        }
    }

    # Splitters of the current layout: a list of {panedwindow orient where}
    method sashes {} {
        set r {}
        foreach {pw o where} $Sashes {
            if {[winfo exists $pw]} {lappend r [list $pw $o $where]}
        }
        return $r
    }

    method _raiseAll {w} {
        raise $w
        switch -- [winfo class $w] {
            Panedwindow {foreach c [$w panes] {my _raiseAll $c}}
            TNotebook   {foreach c [$w tabs] {raise $c}}
        }
    }

    method _box {orient items} {
        set items [lmap i $items {if {[dict size $i]} {set i} else continue}]
        switch [llength $items] {
            0 {return {}}
            1 {return [lindex $items 0]}
        }
        set c 0
        foreach i $items {if {[dict get $i central]} {set c 1}}
        dict create kind pw orient $orient items $items key "" central $c
    }

    method _layoutTree {} {
        foreach a $::dock::areas {
            set A($a) [my _nodeItem $Area($a) $a]
        }
        set c {}
        if {$Central ne "" && [winfo exists $Central]} {
            set c [dict create kind leaf widget $Central key __central central 1]
        }
        set ls [expr {$Corner(topleft) eq "left" && $Corner(bottomleft) eq "left"}]
        set rs [expr {$Corner(topright) eq "right" && $Corner(bottomright) eq "right"}]
        set mid [my _box horizontal [list [if {$ls} {list} {set A(left)}] $c \
                                          [if {$rs} {list} {set A(right)}]]]
        set col [my _box vertical [list $A(top) $mid $A(bottom)]]
        my _box horizontal [list [if {$ls} {set A(left)} {list}] $col \
                                 [if {$rs} {set A(right)} {list}]]
    }

    method _nodeItem {id area} {
        if {$id eq ""} {return {}}
        set n $Node($id)
        if {[dict get $n type] eq "tabs"} {
            set vis [lmap d [dict get $n docks] {if {[my _shown $d]} {set d} else continue}]
            if {![llength $vis]} {return {}}
            return [dict create kind tabs id $id docks $vis area $area key $id central 0]
        }
        # Qt keeps the place of a closed or floating dock: its neighbour
        # (the previous visible one, else the next) covers that space until
        # it comes back, so the dock area keeps its size.
        set o [dict get $n orient]
        set i [expr {$o eq "horizontal" ? 0 : 1}]
        set items {}
        set pend 0
        foreach c [dict get $n children] {
            set it [my _nodeItem $c $area]
            if {[dict size $it]} {
                # back on screen: it takes part in lending again
                if {[dict exists $Node($c) absorbed]} {dict unset Node($c) absorbed}
                if {$pend} {set it [my _addExtra $it $i $pend]; set pend 0}
                lappend items $it
                continue
            }
            # its space was taken in by its siblings (see _absorbLent)
            if {[dict exists $Node($c) absorbed]} continue
            set e [my _extent $c $i 1]
            if {$e eq ""} continue
            incr e $Opt(-sashwidth)
            if {[llength $items]} {
                lset items end [my _addExtra [lindex $items end] $i $e]
            } else {
                incr pend $e
            }
        }
        switch [llength $items] {
            0 {return {}}
            1 {return [lindex $items 0]}
        }
        dict create kind pw orient $o items $items key $id central 0 area $area
    }

    method _addExtra {item i e} {
        set k ex$i
        dict set item $k [expr {([dict exists $item $k] ? [dict get $item $k] : 0) + $e}]
        if {[dict get $item kind] eq "tabs"} {
            dict set ExtraOf [dict get $item id] $i [dict get $item $k]
        }
        return $item
    }

    method _buildItem {item} {
        switch -- [dict get $item kind] {
            leaf {
                set w [dict get $item widget]
            }
            tabs {
                set id [dict get $item id]
                set docks [dict get $item docks]
                # Qt: when the current tab floats or closes another one
                # becomes current, and stays so when the first comes back
                if {[dict get $Node($id) current] ni $docks} {
                    dict set Node($id) current [lindex $docks 0]
                }
                if {[llength $docks] == 1} {
                    set w [lindex $docks 0]
                } else {
                    set w $W.__nb[incr WSeq]
                    set area [dict get $item area]
                    set pos $TabPos($area)
                    if {[my _opt verticaltabs]} {
                        if {$area eq "left"} {set pos w} elseif {$area eq "right"} {set pos e}
                    }
                    ttk::notebook $w -style [::dock::_nbStyle $pos] -takefocus 0
                    lappend BuiltWidgets $w
                    foreach d $docks {
                        $w add $d -text [$d cget -title] -sticky nsew
                    }
                    set cur [dict get $Node($id) current]
                    if {$cur ni $docks} {set cur [lindex $docks 0]}
                    $w select $cur
                    bindtags $w [linsert [bindtags $w] 1 ::dock::Tabs]
                    bind $w <<NotebookTabChanged>> [list $Self _tabChanged $w $id]
                }
                dict set LeafWidget $id $w
                dict set KeyWidget $id $w
            }
            pw {
                set o [dict get $item orient]
                set w $W.__pw[incr WSeq]
                panedwindow $w -orient $o -borderwidth 0 -sashwidth $Opt(-sashwidth) \
                    -sashpad 0 -showhandle 0 -opaqueresize 1
                # after the class binding moved the sash: finish drawing (see
                # ::dock::_sashDrawn)
                bindtags $w [linsert [bindtags $w] 2 ::dock::Sash]
                lappend BuiltWidgets $w
                lappend Sashes $w $o [expr {[dict exists $item area] ? [dict get $item area] : "main"}]
                set i [expr {$o eq "horizontal" ? 0 : 1}]
                set dim [expr {$o eq "horizontal" ? "-width" : "-height"}]
                foreach child [dict get $item items] {
                    set cw [my _buildItem $child]
                    # Qt behaviour: the central widget absorbs size changes,
                    # dock areas keep their size.
                    set st [expr {![dict get $item central] || [dict get $child central]
                                  ? "always" : "never"}]
                    set opts [list -sticky nsew -minsize $Opt(-minsize) -stretch $st]
                    if {![dict get $child central]} {
                        set sz [my _itemSize $child $i]
                        if {$sz ne ""} {lappend opts $dim $sz}
                    }
                    $w add $cw {*}$opts
                }
            }
        }
        set k [dict get $item key]
        if {$k ne ""} {dict set KeyWidget $k $w}
        return $w
    }

    method _notifyLocations {} {
        foreach d [my dockwidgets] {
            set a [my dockwidgetarea $d]
            if {$a ne ""} {set LastArea($d) $a}
            if {![info exists Loc($d)] || $Loc($d) ne $a} {
                set Loc($d) $a
                event generate $d <<DockLocationChanged>> -data $a
                ::$d _locationChanged
            }
        }
    }

    method _forgetFromContainer {dock} {
        foreach w $BuiltWidgets {
            if {![winfo exists $w]} continue
            switch -- [winfo class $w] {
                Panedwindow {if {$dock in [$w panes]} {$w forget $dock; return}}
                TNotebook   {if {$dock in [$w tabs]}  {$w forget $dock; return}}
            }
        }
        if {[winfo manager $dock] eq "pack"} {pack forget $dock}
    }

    # ==================================================================
    #  Internal API called by DockWidget / bindings
    # ==================================================================

    method _unregister {dock} {
        if {$Destroying} return
        set i [lsearch -exact $Docks $dock]
        if {$i < 0} return
        set Docks [lreplace $Docks $i $i]
        my _groupRemove $dock
        my _detach $dock
        unset -nocomplain DockSize($dock) LastArea($dock) Loc($dock)
        if {[dict size $Drag] && [dict get $Drag dock] eq $dock} {my _dragCancel}
        my _scheduleRebuild
    }

    method _floatDock {dock geom} {
        if {[$dock isfloating]} {
            if {$geom ne ""} {wm geometry $dock $geom}
            return
        }
        my _snapshotSizes
        if {$geom eq "" && [winfo ismapped $dock]} {
            # float it at the very place where it is now (like Qt)
            set geom [format %dx%d+%d+%d [winfo width $dock] [winfo height $dock] \
                          [winfo rootx $dock] [winfo rooty $dock]]
        }
        my _forgetFromContainer $dock
        $dock _toToplevel $geom
        my _rebuild
    }

    method _redockDock {dock} {
        if {![$dock isfloating]} return
        my _snapshotSizes
        my _groupRemove $dock
        $dock _toChild
        if {[my _leafOf $dock] eq ""} {
            set a [my _fallbackArea $dock]
            my _addToArea $a $dock [my _natural $a] 1
        }
        my _rebuild
    }

    method _dockVisibilityChanged {dock} {
        if {![$dock isvisible]} {my _groupRemove $dock}
        if {[$dock isfloating]} return
        my _snapshotSizes
        if {[$dock isvisible] && [my _leafOf $dock] eq ""} {
            set a [my _fallbackArea $dock]
            my _addToArea $a $dock [my _natural $a] 1
        }
        my _rebuild
    }

    method _dockTitleChanged {dock} {
        set g [my _groupOf $dock]
        if {$g ne ""} {my _groupStrips $g}
        foreach w $BuiltWidgets {
            if {[winfo exists $w] && [winfo class $w] eq "TNotebook" && $dock in [$w tabs]} {
                $w tab $dock -text [$dock cget -title]
            }
        }
    }

    method _raiseDock {dock} {
        set l [my _leafOf $dock]
        if {$l eq ""} return
        dict set Node($l) current $dock
        if {[dict exists $LeafWidget $l]} {
            set w [dict get $LeafWidget $l]
            if {[winfo class $w] eq "TNotebook" && $dock in [$w tabs]} {$w select $dock}
        }
    }

    method _tabChanged {nb id} {
        if {![info exists Node($id)] || ![winfo exists $nb]} return
        set cur [$nb select]
        if {$cur eq ""} return
        set old [dict get $Node($id) current]
        dict set Node($id) current $cur
        if {$old ne $cur} {
            if {[::dock::_isDock $old]} {event generate $old <<VisibilityChanged>> -data 0}
            event generate $cur <<VisibilityChanged>> -data 1
            event generate $W <<TabifiedDockWidgetActivated>> -data $cur
        }
    }

    # ==================================================================
    #  Floating groups (dock option groupeddragging)
    #
    #  A Tk window cannot be moved into another toplevel, so the docks of
    #  a group stay separate floating windows.  They share one geometry,
    #  only the current one is shown, and each of them shows a strip with
    #  the tabs of the whole group (the strip is a child of the dock).
    # ==================================================================

    method _groupOf {dock} {
        dict for {g e} $Groups {
            if {$dock in [dict get $e docks]} {return $g}
        }
        return ""
    }

    # The window that is shown for a floating dock: itself, or the current
    # dock of its group
    method _groupShown {dock} {
        set g [my _groupOf $dock]
        expr {$g eq "" ? $dock : [dict get $Groups $g current]}
    }

    # Put floating docks into one group, with current in front.  Groups
    # the docks are already in are merged; the group takes the place of
    # the window shown for the first dock.
    method _groupJoin {docks current} {
        set geom [wm geometry [my _groupShown [lindex $docks 0]]]
        set all {}
        foreach d $docks {
            set g [my _groupOf $d]
            set ms [expr {$g eq "" ? [list $d] : [dict get $Groups $g docks]}]
            if {$g ne ""} {my _groupDissolve $g}
            foreach m $ms {if {$m ni $all} {lappend all $m}}
        }
        if {[llength $all] < 2} return
        set g g[incr GSeq]
        dict set Groups $g [dict create docks $all current $current]
        foreach d $all {
            wm geometry $d $geom
            if {$d ne $current} {wm withdraw $d}
        }
        if {[$current isvisible]} {wm deiconify $current; raise $current}
        my _groupStrips $g
        return $g
    }

    # Tab strips of a group, rebuilt in every member
    method _groupStrips {g} {
        set docks [dict get $Groups $g docks]
        set cur [dict get $Groups $g current]
        foreach d $docks {
            my _killStrip $d
            set s $d.__gtabs[incr GSeq]
            dict set Strips $d $s
            ttk::notebook $s -style [::dock::_nbStyle s] -takefocus 0
            set i 0
            foreach x $docks {
                $s add [frame $s.p[incr i] -width 1 -height 1] -text [$x cget -title]
            }
            set ::dock::gtab($s) $docks
            bind $s <Destroy> {unset -nocomplain ::dock::gtab(%W)}
            $s select [lsearch -exact $docks $cur]
            bindtags $s [linsert [bindtags $s] 1 ::dock::Tabs]
            ::$d _setGroupBar $s
        }
    }

    # Remove the tab strip of dock.  The strip a tab drag started from
    # still gets the mouse events of that drag: it is only unpacked, and
    # destroyed when the drag is over (see _dragEnd).
    method _killStrip {dock} {
        if {![dict exists $Strips $dock]} return
        set s [dict get $Strips $dock]
        dict unset Strips $dock
        if {![winfo exists $s]} return
        if {[dict size $Drag] && [dict get $Drag srcw] eq $s} {
            pack forget $s
            lappend Dead $s
        } else {
            destroy $s
        }
    }
    method _dragEnd {} {
        if {[llength $Dead]} {
            after idle [list destroy {*}$Dead]
            set Dead {}
        }
    }

    # Show dock in front of its group (when it is in one)
    method _groupSelect {dock} {
        set g [my _groupOf $dock]
        if {$g eq ""} return
        set old [dict get $Groups $g current]
        if {$old ne $dock} {
            wm geometry $dock [wm geometry $old]
            dict set Groups $g current $dock
            if {[$dock isvisible]} {wm deiconify $dock}
            wm withdraw $old
        }
        raise $dock
        set docks [dict get $Groups $g docks]
        foreach d $docks {
            if {[dict exists $Strips $d]} {[dict get $Strips $d] select [lsearch -exact $docks $dock]}
        }
    }

    # Take dock out of its group.  It keeps its window (shown or not as it
    # is); when it was in front, the next one takes its place.
    method _groupRemove {dock} {
        set g [my _groupOf $dock]
        if {$g eq ""} return
        set docks [dict get $Groups $g docks]
        set rest [lsearch -all -inline -not -exact $docks $dock]
        set wasCur [expr {[dict get $Groups $g current] eq $dock}]
        if {[winfo exists $dock]} {
            catch {::$dock _setGroupBar ""}
            my _killStrip $dock
        }
        set next [lindex $rest 0]
        if {$wasCur && [winfo exists $dock]} {
            wm geometry $next [wm geometry $dock]
        }
        if {[llength $rest] < 2} {
            my _groupDissolve $g
        } else {
            dict set Groups $g docks $rest
            if {$wasCur} {dict set Groups $g current $next}
            my _groupStrips $g
        }
        if {$wasCur && [$next isvisible]} {wm deiconify $next; raise $next}
    }

    # End a group: every member keeps its window, without tabs.  show 1
    # shows the windows of the visible members that were behind.
    method _groupDissolve {g {show 0}} {
        if {![dict exists $Groups $g]} return
        set docks [dict get $Groups $g docks]
        dict unset Groups $g
        foreach d $docks {
            if {![winfo exists $d]} continue
            catch {::$d _setGroupBar ""}
            my _killStrip $d
            if {$show && [$d isvisible] && [$d isfloating]} {wm deiconify $d}
        }
    }

    # Dock a whole group at target: the front dock goes there, the others
    # become tabs next to it
    method _dropGroup {g target} {
        set docks [dict get $Groups $g docks]
        set cur [dict get $Groups $g current]
        my _groupDissolve $g
        my _dropDock $cur $target
        set leaf [my _leafOf $cur]
        if {$leaf eq ""} return
        foreach d $docks {
            if {$d eq $cur} continue
            if {[$d isfloating]} {$d _toChild}
            if {![$d isvisible]} {$d _setHidden 0}
            my _detach $d
            set leaf [my _leafOf $cur]
            my _tabInto $leaf $d end
        }
        dict set Node($leaf) current $cur
        my _rebuild
    }

    # Drop on a floating dock: make a group with it (or join its group).
    # grp is the group being dragged along with dock, if any.
    method _dropFloating {dock target {grp ""}} {
        set t [dict get $target dock]
        set docks [list $dock]
        if {$grp ne "" && [dict exists $Groups $grp]} {
            set docks [dict get $Groups $grp docks]
        }
        if {![$dock isfloating]} {my _floatDock $dock [wm geometry [my _groupShown $t]]}
        if {![$dock isvisible]} {$dock _setHidden 0}
        my _groupJoin [list $t {*}$docks] $dock
    }

    # ==================================================================
    #  Drag & drop
    # ==================================================================

    # src is "title" or "tab"; srcw is the widget that got the button press
    # (it receives the keyboard focus during the drag so Escape cancels).
    method _dragPress {dock X Y src {srcw ""}} {
        # a dropped dock is still gliding into place
        if {[dict exists $Anim land]} return
        set Drag [dict create dock $dock x0 $X y0 $Y started 0 src $src \
                      srcw $srcw target {} live 0]
        # the title bar of a dock in a floating group moves the whole group,
        # a tab only that dock
        set g [my _groupOf $dock]
        if {$g ne "" && $src eq "title"} {dict set Drag group $g}
        if {$src eq "tab" && (![$dock isfloating] || $g ne "")} {
            dict set Drag offx 40
            dict set Drag offy 10
        } else {
            dict set Drag offx [expr {$X - [winfo rootx $dock]}]
            dict set Drag offy [expr {$Y - [winfo rooty $dock]}]
        }
    }

    method _dragCancel {} {
        my _hidePreview
        after idle [list $Self _dragEnd]
        if {[dict size $Drag] && [dict get $Drag started] && [dict exists $Drag needRebuild]} {
            # live drag of a docked widget: put it back where it was
            set dock [dict get $Drag dock]
            set Drag {}
            if {[winfo exists $dock]} {my _redockDock $dock} else {my _rebuild}
            set Frozen 0
            return
        }
        set Drag {}
        set Frozen 0
    }

    method _dragMotion {X Y s} {
        if {![dict size $Drag]} return
        set dock [dict get $Drag dock]
        if {![winfo exists $dock]} {set Drag {}; return}
        if {![dict get $Drag started]} {
            set th $::dock::dragThreshold
            if {abs($X - [dict get $Drag x0]) < $th && abs($Y - [dict get $Drag y0]) < $th} return
            set floating [$dock isfloating]
            if {!$floating && ![$dock hasfeature movable]} {set Drag {}; return}
            dict set Drag started 1
            dict set Drag canDock [$dock hasfeature movable]
            if {$floating} {
                if {[dict get $Drag src] eq "tab" && [my _groupOf $dock] ne ""} {
                    # a tab dragged out of a floating group
                    my _groupRemove $dock
                    wm geometry $dock +[expr {$X - [dict get $Drag offx]}]+[expr {$Y - [dict get $Drag offy]}]
                    wm deiconify $dock
                    raise $dock
                }
                dict set Drag live 1
            } elseif {$Opt(-dragmode) eq "live" && [$dock hasfeature floatable]} {
                # Qt behaviour: undock immediately and let it follow the mouse
                set w [winfo width $dock]
                set h [winfo height $dock]
                set ox [dict get $Drag offx]
                if {$ox > $w - 10} {
                    set ox [expr {$w / 2}]
                    dict set Drag offx $ox
                }
                my _snapshotSizes
                set Frozen 1
                my _forgetFromContainer $dock
                $dock _toToplevel [format %dx%d+%d+%d $w $h \
                    [expr {$X - $ox}] [expr {$Y - [dict get $Drag offy]}]] 0
                dict set Drag live 1
                dict set Drag needRebuild 1
            } else {
                dict set Drag live 0
            }
            dict set Drag size [list [winfo width $dock] [winfo height $dock]]
            set srcw [dict get $Drag srcw]
            if {$srcw ne "" && [winfo exists $srcw]} {catch {focus -force $srcw}}
        }
        set x [expr {$X - [dict get $Drag offx]}]
        set y [expr {$Y - [dict get $Drag offy]}]
        if {[dict get $Drag live]} {
            wm geometry $dock +$x+$y
        }
        set target {}
        # Holding Control prevents docking
        if {[dict get $Drag canDock] && !($s & 4)} {
            set target [my _hitTest $dock $X $Y]
        }
        dict set Drag target $target
        if {[dict size $target]} {
            my _showPreview [dict get $target rect]
        } elseif {![dict get $Drag live] && [$dock hasfeature floatable]} {
            lassign [dict get $Drag size] w h
            my _showPreview [list $x $y [expr {$x + $w}] [expr {$y + $h}]]
        } else {
            my _hidePreview
        }
    }

    method _dragRelease {X Y s} {
        if {![dict size $Drag]} return
        set d $Drag
        set Drag {}
        my _dragEnd
        my _hidePreview
        if {![dict get $d started]} {set Frozen 0; return}
        set dock [dict get $d dock]
        if {![winfo exists $dock]} {set Frozen 0; my _rebuild; return}
        set target [dict get $d target]
        set grp [expr {[dict exists $d group] ? [dict get $d group] : ""}]
        if {[dict size $target]} {
            if {[dict get $d live] && [my _opt animated] && $::dock::animtime > 0} {
                # let the window glide into its new place first
                my _glide land $dock [dict get $target rect] \
                    [list $Self _finishDrop $dock $target $grp]
                return
            }
            my _finishDrop $dock $target $grp
            return
        } elseif {[dict get $d live]} {
            if {[dict exists $d needRebuild]} {my _rebuild}
        } elseif {[$dock hasfeature floatable]} {
            lassign [dict get $d size] w h
            my _floatDock $dock [format %dx%d+%d+%d $w $h \
                [expr {$X - [dict get $d offx]}] [expr {$Y - [dict get $d offy]}]]
        }
        set Frozen 0
    }

    method _dragStarted {} {
        expr {[dict size $Drag] && [dict get $Drag started]}
    }

    method _finishDrop {dock target grp} {
        dict unset Anim land
        if {[winfo exists $dock]} {
            if {[dict get $target kind] eq "float"} {
                my _dropFloating $dock $target $grp
            } elseif {$grp ne "" && [dict exists $Groups $grp]} {
                my _dropGroup $grp $target
            } else {
                my _dropDock $dock $target
            }
        } else {
            my _rebuild
        }
        set Frozen 0
    }

    # Move toplevel win to rect "to" (root coordinates) in ::dock::animtime
    # ms, then evaluate done
    method _glide {key win to done} {
        set n [expr {max(1, $::dock::animtime / 15)}]
        lassign $to x2 y2 x3 y3
        set from [list [winfo rootx $win] [winfo rooty $win] [winfo width $win] [winfo height $win]]
        set to [list $x2 $y2 [expr {max(1, $x3 - $x2)}] [expr {max(1, $y3 - $y2)}]]
        my _glideStep $key $win $from $to 1 $n $done
    }
    method _glideStep {key win from to k n done} {
        dict unset Anim $key
        if {![winfo exists $win]} {uplevel #0 $done; return}
        set f [expr {1 - (1 - double($k) / $n) ** 2}]
        set g [lmap a $from b $to {expr {round($a + ($b - $a) * $f)}}]
        catch {wm geometry $win [format %dx%d+%d+%d {*}[lrange $g 2 3] {*}[lrange $g 0 1]]}
        if {$k >= $n} {
            update idletasks
            uplevel #0 $done
            return
        }
        dict set Anim $key [after 15 [list $Self _glideStep $key $win $from $to [incr k] $n $done]]
    }

    method _dropDock {dock target} {
        my _snapshotSizes
        my _groupRemove $dock
        if {[$dock isfloating]} {$dock _toChild}
        if {![$dock isvisible]} {$dock _setHidden 0}
        my _detach $dock
        switch -- [dict get $target kind] {
            area  {my _insertAtArea $dock [dict get $target area] [dict get $target where]}
            tab   {
                set g [dict get $target leaf]
                set i [lsearch -exact [dict get $Node($g) docks] [dict get $target before]]
                my _tabInto $g $dock [expr {$i < 0 ? 0 : $i}]
            }
            split {my _splitLeaf [dict get $target leaf] $dock [dict get $target side] own}
        }
        my _rebuild
    }

    # Thin strip of rect r along side, used for drop previews
    method _strip {r side ds} {
        lassign $r x1 y1 x2 y2
        lassign $ds dw dh
        set tw [expr {max(20, min($dw, ($x2 - $x1) / 3))}]
        set th [expr {max(20, min($dh, ($y2 - $y1) / 3))}]
        switch -- $side {
            left   {list $x1 $y1 [expr {$x1 + $tw}] $y2}
            right  {list [expr {$x2 - $tw}] $y1 $x2 $y2}
            top    {list $x1 $y1 $x2 [expr {$y1 + $th}]}
            bottom {list $x1 [expr {$y2 - $th}] $x2 $y2}
        }
    }

    # Find the drop target under root coordinates X,Y, using the same rules
    # as Qt does.  Returns a dict
    #   kind area  area A where end   rect R   (empty area, 80px edge band)
    #   kind tab   leaf ID index I    rect R
    #   kind split leaf ID side S     rect R
    #   kind float dock D              rect R   (groupeddragging)
    # or an empty dict.
    method _hitTest {dock X Y} {
        # 0. Over another floating window (groupeddragging): tab with it
        if {[my _opt groupeddragging] && [$dock hasfeature floatable]} {
            set skip [list $dock]
            if {[dict size $Drag] && [dict get $Drag dock] eq $dock && [dict exists $Drag group]} {
                set skip [dict get $Groups [dict get $Drag group] docks]
            }
            foreach d $Docks {
                if {$d in $skip || ![winfo exists $d] || ![$d isfloating]
                    || ![$d isvisible] || ![winfo ismapped $d]} continue
                set r [::dock::_rect $d]
                if {[::dock::_inRect $X $Y $r]} {
                    return [dict create kind float dock $d rect $r]
                }
            }
        }
        if {![winfo ismapped $W]} {return {}}
        set mr [::dock::_rect $W]
        if {![::dock::_inRect $X $Y $mr]} {return {}}
        lassign $mr mx1 my1 mx2 my2
        set allowed [$dock allowedareas]

        # 1. Over a docked group: split it or join its tabs
        set used {}
        dict for {id w} $LeafWidget {
            if {![info exists Node($id)] || ![winfo exists $w] || ![winfo ismapped $w]} continue
            set vis [lmap d [dict get $Node($id) docks] {
                if {$d ne $dock && [my _shown $d]} {set d} else continue
            }]
            if {![llength $vis]} continue
            set area [lindex [my _parentOf $id] 1]
            lappend used $area
            set r [::dock::_rect $w]
            if {![::dock::_inRect $X $Y $r]} continue
            if {$area ni $allowed} {return {}}
            return [my _groupTarget $id $area $r $X $Y $w]
        }

        # 2. Empty dock areas: a band of 80 pixels along the main window
        #    edge (Qt: EmptyDropAreaSize)
        set band 80
        foreach a $::dock::areas {
            if {$a in $used || $a ni $allowed} continue
            switch -- $a {
                left   {set r [list $mx1 $my1 [expr {min($mx2, $mx1 + $band)}] $my2]}
                right  {set r [list [expr {max($mx1, $mx2 - $band)}] $my1 $mx2 $my2]}
                top    {set r [list $mx1 $my1 $mx2 [expr {min($my2, $my1 + $band)}]]}
                bottom {set r [list $mx1 [expr {max($my1, $my2 - $band)}] $mx2 $my2]}
            }
            if {[::dock::_inRect $X $Y $r]} {
                return [dict create kind area area $a where end \
                    rect [my _strip $mr $a [my _initialSize $dock]]]
            }
        }
        return {}
    }

    # Qt's dockPosHelper(): which part of a dock group is under the mouse.
    #   o = orientation of the split the group lives in
    method _groupTarget {id area r X Y w} {
        lassign $r x1 y1 x2 y2
        set x [expr {$X - $x1}]
        set y [expr {$Y - $y1}]
        set wd [expr {max(1, $x2 - $x1)}]
        set ht [expr {max(1, $y2 - $y1)}]
        set p [lindex [my _parentOf $id] 0]
        set o [expr {$p eq "" ? [my _natural $area] : [dict get $Node($p) orient]}]
        set nested [my _opt allownested]
        set tab 0
        if {[my _opt forcetabbed]} {
            set tab 1
        } elseif {[my _opt allowtabbed]} {
            if {$nested} {
                # centre rectangle: 2/3 of the width and of the height
                set tab [expr {$x > $wd / 6 && $x < $wd * 5 / 6 && $y > $ht / 6 && $y < $ht * 5 / 6}]
            } elseif {$o eq "horizontal"} {
                set tab [expr {$x > $wd / 6 && $x < $wd * 5 / 6}]
            } else {
                set tab [expr {$y > $ht / 6 && $y < $ht * 5 / 6}]
            }
        }
        if {$tab} {
            # new tab goes to the front, or where the mouse is over the tab row
            set before ""
            if {[winfo class $w] eq "TNotebook"} {
                set i [$w identify tab [expr {$X - [winfo rootx $w]}] [expr {$Y - [winfo rooty $w]}]]
                if {$i ne ""} {set before [lindex [$w tabs] $i]}
            }
            return [dict create kind tab leaf $id before $before rect $r]
        }
        if {$nested} {
            if {$o eq "horizontal"} {
                if {$x < $wd / 3} {set best left} elseif {$x > 2 * $wd / 3} {set best right} \
                    elseif {$y < $ht / 2} {set best top} else {set best bottom}
            } else {
                if {$y < $ht / 3} {set best top} elseif {$y > 2 * $ht / 3} {set best bottom} \
                    elseif {$x < $wd / 2} {set best left} else {set best right}
            }
        } elseif {$o eq "horizontal"} {
            set best [expr {$x < $wd / 2 ? "left" : "right"}]
        } else {
            set best [expr {$y < $ht / 2 ? "top" : "bottom"}]
        }
        set w2 [expr {($x2 - $x1) / 2}]
        set h2 [expr {($y2 - $y1) / 2}]
        switch -- $best {
            left   {set pr [list $x1 $y1 [expr {$x1 + $w2}] $y2]}
            right  {set pr [list [expr {$x2 - $w2}] $y1 $x2 $y2]}
            top    {set pr [list $x1 $y1 $x2 [expr {$y1 + $h2}]]}
            bottom {set pr [list $x1 [expr {$y2 - $h2}] $x2 $y2]}
        }
        dict create kind split leaf $id side $best rect $pr
    }

    method _showPreview {r} {
        set p $W.__preview
        if {![winfo exists $p]} {
            toplevel $p -background $Opt(-previewcolor) -borderwidth 0 \
                -highlightthickness 0
            wm withdraw $p
            wm overrideredirect $p 1
            catch {wm attributes $p -topmost 1}
            catch {wm attributes $p -alpha 0.35}
        }
        # "animated": an already shown preview glides to the new place
        if {[my _opt animated] && $::dock::animtime > 0 && [wm state $p] eq "normal"} {
            dict set Anim previewTo $r
            if {![dict exists $Anim preview]} {my _previewStep}
            return
        }
        dict unset Anim previewTo
        my _previewPlace $r
        if {[wm state $p] ne "normal"} {wm deiconify $p}
        raise $p
    }

    method _previewPlace {r} {
        lassign $r x1 y1 x2 y2
        wm geometry $W.__preview [format %dx%d+%d+%d [expr {max(1, $x2 - $x1)}] \
                                      [expr {max(1, $y2 - $y1)}] $x1 $y1]
    }

    # one step of the preview glide: a part of the way that is left, so a
    # new target in between is followed smoothly
    method _previewStep {} {
        dict unset Anim preview
        set p $W.__preview
        if {![winfo exists $p] || ![dict exists $Anim previewTo]} return
        set to [dict get $Anim previewTo]
        if {![regexp {^(\d+)x(\d+)\+(-?\d+)\+(-?\d+)$} [wm geometry $p] -> w h x y]} {
            my _previewPlace $to
            return
        }
        set cur [list $x $y [expr {$x + $w}] [expr {$y + $h}]]
        # about 45% of the rest per 15 ms: there in about animtime
        set k [expr {min(0.9, 15.0 * 3 / $::dock::animtime)}]
        set done 1
        set nxt [lmap a $cur b $to {
            set v [expr {round($a + ($b - $a) * $k)}]
            if {abs($b - $v) <= 1} {set v $b} else {set done 0}
            set v
        }]
        my _previewPlace $nxt
        raise $p
        if {!$done} {
            dict set Anim preview [after 15 [list $Self _previewStep]]
        }
    }

    method _hidePreview {} {
        if {[dict exists $Anim preview]} {after cancel [dict get $Anim preview]}
        dict unset Anim preview
        dict unset Anim previewTo
        if {[winfo exists $W.__preview]} {wm withdraw $W.__preview}
    }

    # Debug/test helper: current drop target as a dict
    method droptarget {dock X Y} {my _hitTest $dock $X $Y}

    export _unregister _floatDock _redockDock _dockVisibilityChanged \
        _dockTitleChanged _raiseDock _dragPress _dragMotion _dragRelease \
        _dragCancel _dragStarted _groupSelect
}

package provide dockwidget $::dock::version
