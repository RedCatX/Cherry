module cherry.ui.themes.aero_test;

/// The tests of the theme of Windows 7, which need a window.

version (unittest):

import cherry.platform : SystemColors;
import cherry.platform.render : Color, DashStyle, Point, Rect, Size, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.buttonbase : ButtonBase;
import cherry.ui.controls.checkbox : CheckBox;
import cherry.ui.controls.grid : Grid;
import cherry.ui.controls.polygon : Polygon;
import cherry.ui.controls.radiobutton : RadioButton;
import cherry.ui.controls.repeatbutton : RepeatButton;
import cherry.ui.controls.scrollbar : ScrollBar;
import cherry.ui.controls.scrollviewer : ScrollBarMode, ScrollViewer;
import cherry.ui.controls.stackpanel : Orientation;
import cherry.ui.controls.thumb : Thumb;
import cherry.ui.controls.togglebutton : ToggleButton;
import cherry.ui.controls.track : Track;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : Key, ModifierKeys, MouseButton;
import cherry.ui.media.brush : Brush, SolidColorBrush;
import cherry.ui.palette : Palette;
import cherry.ui.testing : makeWindow, TestWindow;
import cherry.ui.theme;
import cherry.ui.themes.aero;
import cherry.ui.themes.fluent : FluentTheme;

import std.meta : AliasSeq;

/// Runs it with a window in the theme of Windows 7, on a system with these colours.
private void inAero(void delegate(TestWindow) what, SystemColors system = SystemColors.init)
{
    Theme.useSystem(system);
    Theme.current = new AeroTheme;
    scope (exit)
    {
        Theme.current = null;
        Theme.mode = ThemeMode.system;
        Theme.systemMayHaveChanged();
    }

    what(makeWindow());
}

/// Puts it into the window at (20, 20), with a size of 100 by 30.
private void show(TestWindow w, ButtonBase button)
{
    button.horizontalAlignment = HorizontalAlignment.left;
    button.verticalAlignment = VerticalAlignment.top;
    button.margin = Thickness(20);
    button.width = 100;
    button.height = 30;
    w.window.content = button;
    w.window.updateLayout();
}

private Color colorOf(Brush brush)
{
    auto solid = cast(SolidColorBrush) brush;
    assert(solid !is null);
    return solid.color;
}

/// Whether it is drawn like something that has been pressed in.
private bool isDown(ButtonBase button)
{
    immutable shadow = button.part!Border("topShadow").visible;
    assert(button.part!Border("leftShadow").visible == shadow);
    assert(button.part!Border("inner").visible != shadow);
    return shadow;
}

unittest
{
    // Every colour is there, those that are drawn here only as well.
    auto theme = new AeroTheme;
    assert(theme.dark is null && !theme.light.isDark);

    static foreach (name; Palette.names)
        assert(__traits(getMember, theme.light, name) !is null, name);

    // And so are those of the controls, with nothing standing in for anything.
    static foreach (Owner; AliasSeq!(AeroTheme, CheckBox, ScrollBar))
        static foreach (color; Owner.Colors.tupleof)
        {{
            enum own = __traits(identifier, color);
            auto brush = __traits(getMember, theme.light.of!Owner, own);
            assert(brush !is null, own);

            static foreach (name; Palette.names)
                assert(brush !is __traits(getMember, theme.light, name), own);
        }}
}

unittest
{
    // It looks the same in both modes, and whatever accent the user has.
    SystemColors system;
    system.accentOnLight = system.accentOnDark = Color.fromJuice("#ff0000");

    inAero((TestWindow w) {
        foreach (mode; [ThemeMode.light, ThemeMode.dark])
        {
            Theme.mode = mode;
            auto palette = w.window.palette;
            assert(!palette.isDark && palette.accent is Theme.current.light.accent);
            assert(w.window.background is palette.window && w.window.foreground is palette.text);
        }
    }, system);
}

unittest
{
    // A button through all that can happen to it.
    inAero((TestWindow w) {
        auto host = w.platform.host;
        auto palette = w.window.palette;
        auto button = new Button;
        show(w, button);

        void looks(Brush background, Brush border, Brush text)
        {
            assert(button.background is background && button.borderBrush is border);
            assert(button.foreground is text);
        }

        auto inner = button.part!Border("inner");
        looks(palette.control, palette.controlBorder, palette.controlText);
        assert(!isDown(button) && inner.borderBrush is palette.of!AeroTheme.innerBorder);

        host.onMouseMove(50, 35);
        looks(palette.controlHot, palette.controlBorderHot, palette.controlTextHot);
        assert(!isDown(button));
        host.onMouseDown(MouseButton.left, 50, 35);
        looks(palette.controlPressed, palette.controlBorderPressed, palette.controlTextPressed);
        assert(isDown(button));
        host.onMouseUp(MouseButton.left, 50, 35);
        host.onMouseLeave();
        looks(palette.control, palette.controlBorder, palette.controlText);

        // It has the keyboard now and shows it, but the dots are for those who use it.
        auto ring = button.part!Border("ring");
        assert(button.isFocused && !isDown(button) && !ring.visible);
        assert(inner.borderBrush is palette.of!AeroTheme.innerBorderFocused);
        button.unfocus();
        assert(inner.borderBrush is palette.of!AeroTheme.innerBorder);
        host.onKeyDown(Key.tab, ModifierKeys.none, false);
        w.window.updateLayout();
        assert(ring.visible && ring.borderBrush is button.foreground && ring.borderDash == DashStyle.dot);

        // Inside, each next to the other: the border, the line of light and the dots.
        assert(button.arrangedRect == Rect(20, 20, 100, 30));
        assert(inner.arrangedRect == Rect(0, 0, 98, 28) && ring.arrangedRect == Rect(1, 1, 96, 26));

        button.enabled = false;
        looks(palette.controlDisabled, palette.controlBorderDisabled, palette.controlTextDisabled);
        assert(!isDown(button));
        button.enabled = true;

        // A background of the program is there in every state.
        auto own = Brush.fromJuice("#ff0000");
        button.background = own;
        host.onMouseMove(50, 35);
        assert(button.isMouseOver && button.background is own);
        host.onMouseDown(MouseButton.left, 50, 35);
        assert(isDown(button) && button.background is own);
        host.onMouseUp(MouseButton.left, 50, 35);

        // It is for all the buttons there are.
        auto repeat = new RepeatButton;
        show(w, repeat);
        assert(repeat.background is palette.control && !isDown(repeat));
    });
}

unittest
{
    // A toggle button stays down while it is on.
    inAero((TestWindow w) {
        auto host = w.platform.host;
        auto palette = w.window.palette;
        auto button = new ToggleButton;
        show(w, button);
        assert(!isDown(button) && button.background is palette.control);

        host.onMouseMove(50, 35);
        assert(!isDown(button) && button.background is palette.controlHot);
        host.onMouseDown(MouseButton.left, 50, 35);
        assert(isDown(button) && button.background is palette.controlPressed);
        host.onMouseUp(MouseButton.left, 50, 35);

        assert(button.checked && button.isMouseOver);
        assert(isDown(button) && button.background is palette.controlPressed);
        assert(button.borderBrush is palette.controlBorderPressed);
        host.onMouseLeave();
        assert(isDown(button) && button.background is palette.controlPressed);

        button.enabled = false;
        assert(!isDown(button) && button.background is palette.controlDisabled);
        button.enabled = true;
        button.checked = false;
        assert(!isDown(button) && button.background is palette.control);
    });
}

/// Puts it into the window at (20, 20) with a text beside it.
private void showBox(TestWindow w, ToggleButton button)
{
    button.content = "Files";
    button.horizontalAlignment = HorizontalAlignment.left;
    button.verticalAlignment = VerticalAlignment.top;
    button.margin = Thickness(20);
    w.window.content = button;
    w.window.updateLayout();
}

/// Goes with it through all that the mouse can do and to where it is disabled, and has the
/// colours of the box and of what it is lined with looked at.
private void throughStates(TestWindow w, ToggleButton button, string box,
                           void delegate(string state) look)
{
    auto host = w.platform.host;
    auto palette = w.window.palette;
    auto outside = button.part!Border(box);

    void looks(Brush background, Brush border, Brush text, string state)
    {
        assert(outside.background is background && outside.borderBrush is border, state);
        assert(button.foreground is text, state);
        look(state);
    }

    auto colors = palette.of!CheckBox;
    looks(colors.background, colors.border, palette.text, "");
    host.onMouseMove(26, 26);
    looks(colors.backgroundHot, colors.borderHot, palette.text, "Hot");

    // Let go of somewhere else, so that it is no click.
    host.onMouseDown(MouseButton.left, 26, 26);
    looks(colors.backgroundPressed, colors.borderPressed, palette.text, "Pressed");
    host.onMouseMove(1, 1);
    host.onMouseUp(MouseButton.left, 1, 1);
    button.enabled = false;
    looks(colors.backgroundDisabled, colors.borderDisabled, palette.controlTextDisabled, "Disabled");
    button.enabled = true;
}

/// The colour of AeroTheme with this name.
private Brush named(Palette palette, string name)
{
    static foreach (color; AeroTheme.Colors.tupleof)
        if (name == __traits(identifier, color))
            return __traits(getMember, palette.of!AeroTheme, __traits(identifier, color));

    assert(false, name);
}

/// Where the box is, and the frame for those who use the keyboard.
private void checkPlaces(TestWindow w, ToggleButton button)
{
    auto host = w.platform.host;
    auto ring = button.part!Border("ring"), bullet = button.part!Grid("bullet");
    immutable width = button.actualWidth, height = button.actualHeight;

    // Around the text, which is beside the box.
    host.onKeyDown(Key.tab, ModifierKeys.none, false);
    w.window.updateLayout();
    assert(button.isFocusVisible && ring.visible && ring.borderDash == DashStyle.dot);
    assert(width > 30 && bullet.arrangedRect == Rect(0, 1, 13, 13));
    assert(ring.arrangedRect == Rect(14, 0, width - 14, height));

    // Without a text it is as large as the box, and the frame is in there.
    button.content = null;
    w.window.updateLayout();
    assert(button.arrangedRect == Rect(20, 20, 13, 13));
    assert(bullet.arrangedRect == Rect(0, 0, 13, 13) && ring.arrangedRect == Rect(1, 1, 11, 11));

    // With more room than that as well.
    button.verticalAlignment = VerticalAlignment.stretch;
    w.window.updateLayout();
    assert(button.actualHeight > 13);
    assert(bullet.arrangedRect == Rect(0, 0, 13, 13) && ring.arrangedRect == Rect(1, 1, 11, 11));
    button.unfocus();
    assert(!ring.visible);
}

unittest
{
    // A check box that is off, on and mixed.
    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto files = new CheckBox;
        showBox(w, files);

        auto inside = files.part!Border("inside"), shine = files.part!Border("shine");
        auto mark = files.part!Polygon("mark"), halo = files.part!Polygon("halo");

        foreach (on; [false, true])
        {
            files.checked = on;
            throughStates(w, files, "box", (string state) {
                // When it is down it shows what it is about to be.
                assert(mark.visible == (on || state == "Pressed"), state);
                assert(halo.visible == (mark.visible && state != "Disabled"), state);
                assert(!shine.visible && mark.fill is named(palette, "mark" ~ state), state);
                assert(inside.borderBrush is named(palette, "insideBorder" ~ state), state);
                assert(inside.background is (state == "Disabled" ? files.background
                                                                 : named(palette, "inside" ~ state)));
            });
        }

        files.mixed = true;
        throughStates(w, files, "box", (string state) {
            assert(!mark.visible && !halo.visible && shine.visible, state);
            assert(inside.background is named(palette, "mixed" ~ state), state);

            // Not all of them differ in everything.
            immutable line = state == "Hot" ? "" : state, light = state == "Disabled" ? "" : state;
            assert(inside.borderBrush is named(palette, "mixedBorder" ~ line), state);
            assert(shine.borderBrush is named(palette, "shine" ~ light), state);
        });

        checkPlaces(w, files);
    });
}

unittest
{
    // A radio button with its dot.
    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto small = new RadioButton;
        showBox(w, small);

        auto circle = small.part!Border("circle"), inside = small.part!Border("inside");
        auto dot = small.part!Border("dot");

        foreach (on; [false, true])
        {
            small.checked = on;
            throughStates(w, small, "circle", (string state) {
                assert(dot.visible == (on || state == "Pressed"), state);
                assert(dot.background is named(palette, "dot" ~ state), state);
                assert(dot.borderBrush is named(palette, state == "Disabled" ? "dotBorderDisabled"
                                                                             : "dotBorder"));
                assert(inside.borderBrush is named(palette, "insideBorder" ~ state), state);
            });
        }

        // Round, one in the other, and in the middle of it.
        w.window.updateLayout();
        assert(circle.cornerRadius == 6.5f && inside.cornerRadius == 4.5f && dot.cornerRadius == 4);
        assert(inside.arrangedRect == Rect(2, 2, 9, 9) && dot.arrangedRect == Rect(2.5, 2.5, 8, 8));

        checkPlaces(w, small);
    });
}

private void click(TestWindow w, int x, int y)
{
    w.platform.host.onMouseMove(x, y);
    w.platform.host.onMouseDown(MouseButton.left, x, y);
    w.platform.host.onMouseUp(MouseButton.left, x, y);
    w.window.updateLayout();
}

unittest
{
    // A scroll bar that goes down and one that lies.
    static void check(TestWindow w, Orientation orientation)
    {
        immutable down = orientation == Orientation.vertical;
        auto host = w.platform.host;
        auto palette = w.window.palette;

        // The same places for both, the first number being the one along the bar.
        Rect rect(float along, float across, float length, float width)
        {
            return down ? Rect(across, along, width, length) : Rect(along, across, length, width);
        }

        void move(int along, int across)
        {
            host.onMouseMove(down ? across : along, down ? along : across);
            w.window.updateLayout();
        }

        void press(int along)
        {
            host.onMouseDown(MouseButton.left, down ? 8 : along, down ? along : 8);
            w.window.updateLayout();
        }

        void release(int along)
        {
            host.onMouseUp(MouseButton.left, down ? 8 : along, down ? along : 8);
            w.window.updateLayout();
        }

        // The colour for this way.
        Brush own(string name) { return named(palette, down ? name : name ~ "Across"); }

        auto bar = new ScrollBar;
        bar.orientation = orientation;
        bar.horizontalAlignment = HorizontalAlignment.left;
        bar.verticalAlignment = VerticalAlignment.top;
        if (down)
            bar.height = 100;
        else
            bar.width = 100;
        bar.maximum = 100;
        bar.viewport = 100;
        w.window.content = bar;
        w.window.updateLayout();

        auto track = bar.part!Track("track");
        auto thumb = bar.part!Thumb("thumb");
        auto shade = bar.part!Border("shade");
        auto back = bar.part!RepeatButton("back"), forward = bar.part!RepeatButton("forward");
        auto backArrow = bar.part!Polygon("backArrow"), forwardArrow = bar.part!Polygon("forwardArrow");

        void isArrow(RepeatButton button, Polygon arrow, string state)
        {
            immutable isRaised = state != "flat";
            assert(button.part!Border("face").visible == isRaised);
            assert(button.part!Border("shadow").visible == isRaised);
            assert(arrow.fill is (isRaised ? named(palette, "arrow" ~ state)
                                           : palette.of!ScrollBar.arrow), state);

            if (isRaised)
            {
                assert(button.part!Border("face").background is own("thumb" ~ state), state);
                assert(button.part!Border("face").borderBrush is named(palette, "thumbBorder" ~ state));
            }
        }

        void isThumb(string state)
        {
            assert(thumb.background is own("thumb" ~ state), state);
            assert(thumb.borderBrush is named(palette, "thumbBorder" ~ state), state);
            assert(thumb.foreground is own("grip" ~ state), state);
        }

        assert(bar.arrangedRect == rect(0, 0, 100, 17));
        assert(back.arrangedRect == rect(0, 0, 17, 17) && forward.arrangedRect == rect(83, 0, 17, 17));
        assert(track.arrangedRect == rect(17, 0, 66, 17) && thumb.arrangedRect == rect(0, 0, 33, 17));
        assert(bar.background is palette.of!ScrollBar.background);
        assert(shade.visible && shade.background is own("trackShade"));

        // They point away from each other, from the middle of what is raised later.
        foreach (arrow; [backArrow, forwardArrow])
            assert(arrow.visualParent.arrangedRect == rect(6, 4, 4, 7));

        bool isWideAt(Polygon arrow, float along)
        {
            return arrow.containsPoint(down ? Point(1, along) : Point(along, 1));
        }

        assert(!isWideAt(backArrow, 0.5) && isWideAt(backArrow, 3.5));
        assert(isWideAt(forwardArrow, 0.5) && !isWideAt(forwardArrow, 3.5));

        // The arrows are flat until the mouse is there, and work before that as well.
        isArrow(back, backArrow, "flat");
        isArrow(forward, forwardArrow, "flat");
        isThumb("");
        press(95);
        release(95);
        assert(bar.value == 16);
        bar.value = 0;

        // Each is told by itself where the mouse is.
        move(70, 8);
        isArrow(back, backArrow, "");
        isArrow(forward, forwardArrow, "");
        isThumb("");
        assert(bar.background is palette.of!ScrollBar.backgroundHot);

        // The light is above, and so is what casts the shadow, whichever way the bar goes.
        assert(back.part!Border("face").arrangedRect == rect(0, 0, 16, 15));
        assert(back.part!Border("shadow").arrangedRect == Rect(0, 2, down ? 16 : 17, down ? 15 : 14));
        move(8, 8);
        isArrow(back, backArrow, "Hot");
        isArrow(forward, forwardArrow, "");
        move(90, 8);
        isArrow(back, backArrow, "");
        isArrow(forward, forwardArrow, "Hot");
        press(90);
        isArrow(forward, forwardArrow, "Pressed");
        release(90);
        isArrow(forward, forwardArrow, "Hot");
        assert(bar.value == 16 && !forward.isFocused && !bar.isFocused);
        bar.value = 0;
        w.window.updateLayout();

        // Taken hold of, it stays as it is wherever the mouse goes, and the arrows do.
        move(30, 8);
        isThumb("Hot");
        press(30);
        isThumb("Pressed");
        move(46, 60);
        assert(!bar.isMouseOver && bar.isDragging && bar.value > 48 && bar.value < 49);
        isThumb("Pressed");
        isArrow(back, backArrow, "");
        host.onMouseUp(MouseButton.left, down ? 60 : 46, down ? 46 : 60);
        w.window.updateLayout();
        isThumb("");
        isArrow(back, backArrow, "flat");

        // What is between them goes a page.
        bar.value = 0;
        w.window.updateLayout();
        move(75, 8);
        press(75);
        release(75);
        assert(bar.value == 100);

        // Not too short to be taken hold of.
        bar.maximum = 1_000_000;
        w.window.updateLayout();
        assert(down ? thumb.actualHeight == 17 : thumb.actualWidth == 17);

        // With nothing to scroll it is all flat, the mouse being there or not.
        bar.maximum = 0;
        w.window.updateLayout();
        assert(bar.isMouseOver && !thumb.visible && !shade.visible);
        assert(bar.background is palette.of!AeroTheme.trackDisabled);
        isArrow(back, backArrow, "flat");
        isArrow(forward, forwardArrow, "flat");

        bar.maximum = 100;
        w.window.updateLayout();
        assert(thumb.visible && shade.visible && bar.background is palette.of!ScrollBar.backgroundHot);
        isArrow(back, backArrow, "");
        bar.enabled = false;
        isArrow(back, backArrow, "flat");
        host.onMouseLeave();
    }

    inAero((TestWindow w) {
        check(w, Orientation.vertical);
        check(w, Orientation.horizontal);
    });
}

unittest
{
    // The scroll bars of a viewer are beside its content and take room from it.
    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto sheet = new Border;
        sheet.width = 50;
        sheet.height = 40;

        auto viewer = new ScrollViewer;
        viewer.horizontalBar = ScrollBarMode.asNeeded;
        viewer.horizontalAlignment = HorizontalAlignment.left;
        viewer.verticalAlignment = VerticalAlignment.top;
        viewer.width = 200;
        viewer.height = 100;
        viewer.content = sheet;
        w.window.content = viewer;
        w.window.updateLayout();

        auto down = viewer.part!ScrollBar("down"), across = viewer.part!ScrollBar("across");
        auto corner = viewer.part!Border("corner");

        void resize(float width, float height)
        {
            sheet.width = width;
            sheet.height = height;
            w.window.updateLayout();
        }

        void isPlain()
        {
            assert(!down.visible && !across.visible && !corner.visible);
            assert(viewer.viewport == Size(200, 100));
        }

        isPlain();

        resize(50, 300);
        assert(down.visible && !across.visible && !corner.visible);
        assert(viewer.viewport == Size(183, 100) && down.arrangedRect == Rect(183, 0, 17, 100));

        resize(400, 40);
        assert(!down.visible && across.visible && !corner.visible);
        assert(viewer.viewport == Size(200, 83) && across.arrangedRect == Rect(0, 83, 200, 17));

        // Both of them, and what is between their ends.
        resize(400, 300);
        assert(down.visible && across.visible && corner.visible);
        assert(viewer.viewport == Size(183, 83));
        assert(down.arrangedRect == Rect(183, 0, 17, 83));
        assert(across.arrangedRect == Rect(0, 83, 183, 17));
        assert(corner.arrangedRect == Rect(183, 83, 17, 17));
        assert(corner.background is palette.of!AeroTheme.corner);

        // They say where it is, and it goes where they say.
        viewer.offset = Point(20, 30);
        assert(down.value == 30 && down.maximum == 217 && down.viewport == 83);
        assert(across.value == 20 && across.maximum == 217 && across.viewport == 183);
        w.window.updateLayout();
        click(w, 191, 75);
        assert(viewer.offset == Point(20, 46) && down.value == 46);
        click(w, 175, 91);
        assert(viewer.offset == Point(36, 46) && across.value == 36);

        // One of them makes the other one necessary, but never both each other.
        resize(190, 300);
        assert(down.visible && across.visible && viewer.viewport == Size(183, 83));
        resize(190, 90);
        isPlain();
        resize(200, 100);
        isPlain();
        resize(200, 101);
        assert(down.visible && across.visible);

        // The dots are around the content and not around the scroll bars.
        auto ring = viewer.part!Border("ring");
        viewer.isTabStop = true;
        click(w, 50, 50);
        assert(viewer.isFocused && !ring.visible);
        viewer.unfocus();
        w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
        w.window.updateLayout();
        assert(viewer.isFocused && ring.visible && ring.borderDash == DashStyle.dot);
        assert(ring.toRootSpace(Point(0, 0)) == Point(1, 1));
        assert(ring.actualWidth == 181 && ring.actualHeight == 81);
        assert(w.window.hitTest(Point(1, 50)) !is ring);

        // There whether it is needed or not.
        viewer.verticalBar = ScrollBarMode.always;
        resize(50, 40);
        assert(down.visible && !across.visible && viewer.viewport == Size(183, 100));
        assert(!down.part!Thumb("thumb").visible);
        assert(down.background is palette.of!AeroTheme.trackDisabled);
    });
}

unittest
{
    // A contrast theme has no light and no shadows, and what matters is still to be seen.
    SystemColors system;
    system.isContrast = true;
    system.window = system.button = Color.white;
    system.windowText = system.buttonText = Color.black;
    system.highlight = Color.fromJuice("#37006e");
    system.highlightText = Color.white;
    system.grayText = Color.fromJuice("#600000");

    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto colors = palette.of!AeroTheme;
        auto button = new Button;
        show(w, button);

        static foreach (name; AliasSeq!("innerBorder", "topShadow", "leftShadow", "inside",
                                        "insideBorder", "halo", "mixedBorder", "shine", "dotBorder",
                                        "trackShade", "trackShadeAcross", "trackDisabled", "corner",
                                        "thumbLight", "thumbShadow"))
            assert(__traits(getMember, colors, name) is null, name);

        // What is in a box can be told from the box, whatever the mouse does.
        static foreach (name; AliasSeq!("mark", "mixed", "dot"))
        {
            assert(__traits(getMember, colors, name) is palette.controlText);
            assert(__traits(getMember, colors, name ~ "Hot") is palette.controlTextHot);
            assert(__traits(getMember, colors, name ~ "Pressed") is palette.accentTextPressed);
            assert(__traits(getMember, colors, name ~ "Disabled") is palette.controlTextDisabled);
        }
        assert(palette.of!CheckBox.background is palette.control);
        assert(palette.of!CheckBox.backgroundHot is palette.controlHot);
        assert(palette.of!CheckBox.backgroundPressed is palette.accentPressed);

        // The thumb and the arrows of a scroll bar are like buttons, whichever way it goes.
        static foreach (state; AliasSeq!("", "Hot", "Pressed"))
        {
            static foreach (way; AliasSeq!("", "Across"))
            {
                assert(__traits(getMember, colors, "thumb" ~ state ~ way)
                       is __traits(getMember, palette, "control" ~ state));
                assert(__traits(getMember, colors, "grip" ~ state ~ way)
                       is __traits(getMember, palette, "controlText" ~ state));
            }
            assert(__traits(getMember, colors, "thumbBorder" ~ state)
                   is __traits(getMember, palette, "controlBorder" ~ state));
            assert(__traits(getMember, colors, "arrow" ~ state)
                   is __traits(getMember, palette, "controlText" ~ state));
        }
        assert(palette.of!ScrollBar.arrow is palette.controlText);

        w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
        assert(button.part!Border("ring").visible);
        assert(button.part!Border("ring").borderBrush is palette.controlText);
        assert(button.borderBrush is palette.controlBorder && palette.controlBorder !is null);

        // One that is down has no shadow to tell it by, and so a filling.
        auto toggle = new ToggleButton;
        toggle.checked = true;
        show(w, toggle);
        w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
        assert(colorOf(toggle.background) == system.highlight);
        assert(colorOf(toggle.borderBrush) == system.highlight);
        assert(colorOf(toggle.foreground) == system.highlightText);
        assert(toggle.part!Border("ring").visible);
        assert(toggle.part!Border("ring").borderBrush is toggle.foreground);
    }, system);
}

unittest
{
    // It can take over from another theme, and give way to it again.
    inAero((TestWindow w) {
        auto button = new Button;
        show(w, button);

        foreach (i; 0 .. 2)
        {
            Theme.current = new FluentTheme;
            w.window.updateLayout();
            assert(button.part!Border("inner") is null && button.part!Border("ring") !is null);
            assert(button.background is w.window.palette.control);

            Theme.current = new AeroTheme;
            w.window.updateLayout();
            assert(button.part!Border("inner") !is null && !isDown(button));
            assert(button.background is Theme.current.light.control);
        }
    });
}

unittest
{
    // Whatever somebody is doing with a button goes on in the new theme.
    inAero((TestWindow w) {
        auto host = w.platform.host;
        auto box = new CheckBox;
        auto own = new SolidColorBrush(Color.white);
        box.background = own;
        show(w, box);

        int clicks;
        box.onClick ~= (Element sender, RoutedEventArgs args) { ++clicks; };

        host.onKeyDown(Key.tab, ModifierKeys.none, false);
        assert(box.isFocused && box.part!Border("ring").visible);

        host.onMouseMove(25, 35);
        host.onMouseDown(MouseButton.left, 25, 35);
        assert(box.isPressed);

        foreach (Theme other; [new FluentTheme, new AeroTheme])
        {
            auto former = box.part!Border("ring");
            Theme.current = other;
            w.window.updateLayout();
            assert(box.part!Border("ring") !is former);
            assert(box.isPressed && box.isMouseOver && box.isFocused && clicks == 0);
            assert(box.background is own, "the program has said so");
        }

        host.onMouseUp(MouseButton.left, 25, 35);
        assert(!box.isPressed && box.checked && clicks == 1);
    });
}

unittest
{
    // A viewer stays where it is, as far as there is as much to scroll in the new theme.
    inAero((TestWindow w) {
        auto host = w.platform.host;
        auto sheet = new Border;
        sheet.width = 400;
        sheet.height = 300;

        auto viewer = new ScrollViewer;
        viewer.horizontalBar = ScrollBarMode.asNeeded;
        viewer.horizontalAlignment = HorizontalAlignment.left;
        viewer.verticalAlignment = VerticalAlignment.top;
        viewer.width = 200;
        viewer.height = 100;
        viewer.content = sheet;
        w.window.content = viewer;
        w.window.updateLayout();

        void change(Theme other)
        {
            Theme.current = other;
            w.window.updateLayout();
        }

        viewer.offset = Point(20, 30);
        change(new FluentTheme);
        assert(viewer.offset == Point(20, 30) && viewer.viewport == Size(200, 100));
        change(new AeroTheme);
        assert(viewer.offset == Point(20, 30) && viewer.viewport == Size(183, 83));
        assert(viewer.part!ScrollBar("down").value == 30);
        assert(viewer.part!ScrollBar("across").value == 20);

        // With the bars over the content there is less to scroll.  At the end it is in
        // both of them.
        viewer.offset = Point(217, 217);
        change(new FluentTheme);
        assert(viewer.offset == Point(200, 200) && sheet.arrangedRect.y == -200);
        change(new AeroTheme);
        assert(viewer.offset == Point(217, 217) && viewer.part!ScrollBar("down").value == 217);

        // The thumb is gone that somebody had hold of, and the new one waits to be taken.
        viewer.offset = Point(0, 0);
        w.window.updateLayout();
        auto thumb = viewer.part!ScrollBar("down").part!Thumb("thumb");
        host.onMouseMove(191, 25);
        host.onMouseDown(MouseButton.left, 191, 25);
        host.onMouseMove(191, 30);
        assert(thumb.isDragging && viewer.offset.y > 0);

        immutable there = viewer.offset;
        change(new FluentTheme);
        assert(!thumb.isDragging && !w.platform.mouseCaptured && viewer.offset == there);
        change(new AeroTheme);
        host.onMouseMove(191, 45);
        assert(viewer.offset == there);
        host.onMouseUp(MouseButton.left, 191, 45);

        thumb = viewer.part!ScrollBar("down").part!Thumb("thumb");
        immutable top = cast(int) thumb.toRootSpace(Point(0, 0)).y;
        host.onMouseDown(MouseButton.left, 191, top + 5);
        host.onMouseMove(191, 90);
        host.onMouseUp(MouseButton.left, 191, 90);
        assert(viewer.offset == Point(0, 217));
    });
}

unittest
{
    // It can also be there for a part of a window only, whose palette comes along.
    inAero((TestWindow w) {
        Theme.current = new FluentTheme;
        Theme.mode = ThemeMode.dark;

        auto corner = new Border;
        auto aero = new AeroTheme;
        auto button = new Button;
        corner.theme = aero;
        corner.child = button;
        w.window.content = corner;
        w.window.updateLayout();

        assert(w.window.palette.isDark && !button.palette.isDark);
        assert(button.part!Border("inner") !is null && button.background is aero.light.control);

        corner.clearValue(Element.themeProperty);
        w.window.updateLayout();
        assert(button.part!Border("inner") is null);
        assert(button.palette is w.window.palette && button.background is w.window.palette.control);
    });
}
