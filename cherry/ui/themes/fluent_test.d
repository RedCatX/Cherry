module cherry.ui.themes.fluent_test;

/// The tests of the Fluent theme, which need a window.

version (unittest):

import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : withDispatcher;
import cherry.platform : SystemColors;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render : Color, GradientPaint, Point, Rect, Size, SolidPaint, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.checkbox : CheckBox;
import cherry.ui.controls.polygon : Polygon;
import cherry.ui.controls.radiobutton : RadioButton;
import cherry.ui.controls.repeatbutton : RepeatButton;
import cherry.ui.controls.scrollbar : ScrollBar;
import cherry.ui.controls.scrollviewer : ScrollBarMode, ScrollViewer;
import cherry.ui.controls.stackpanel : Orientation, StackPanel;
import cherry.ui.controls.thumb : Thumb;
import cherry.ui.controls.togglebutton : ToggleButton;
import cherry.ui.controls.track : Track;
import cherry.ui.element;
import cherry.ui.input : Key, ModifierKeys, MouseButton;
import cherry.ui.media.brush : Brush;
import cherry.ui.palette : Palette;
import cherry.ui.testing : makeWindow, TestWindow;
import cherry.ui.theme;
import cherry.ui.themes.fluent;

private Color colorOf(Brush brush)
{
    return (cast(SolidPaint) brush).color;
}

unittest
{
    // The two palettes have every colour, apart from the ones the user picks.
    import std.algorithm : among;
    import std.meta : AliasSeq;

    auto theme = new FluentTheme;

    foreach (palette; [theme.light, theme.dark])
        static foreach (name; Palette.names)
            static if (!name.among("accent", "accentHot", "accentPressed", "accentText"))
                assert(__traits(getMember, palette, name) !is null, name);

    // So they have for the controls, with nothing standing in for anything.
    foreach (palette; [theme.light, theme.dark])
        static foreach (Owner; AliasSeq!(CheckBox, ScrollBar))
            static foreach (color; Owner.Colors.tupleof)
            {{
                enum own = __traits(identifier, color);
                auto brush = __traits(getMember, palette.of!Owner, own);
                assert(brush !is null, own);

                static foreach (name; Palette.names)
                    assert(brush !is __traits(getMember, palette, name), own);
            }}

    assert(!theme.light.isDark && theme.dark.isDark);
    assert(theme.palette.isWhole);
}

unittest
{
    // A button through all that can happen to it.
    Theme.useSystem(SystemColors.init);
    Theme.current = new FluentTheme;
    scope (exit)
    {
        Theme.current = null;
        Theme.mode = ThemeMode.system;
        Theme.systemMayHaveChanged();
    }

    auto w = makeWindow();
    auto button = new Button;
    button.horizontalAlignment = HorizontalAlignment.left;
    button.verticalAlignment = VerticalAlignment.top;
    button.margin = Thickness(20);
    button.width = 100;
    button.height = 30;
    w.window.content = button;
    w.window.updateLayout();

    auto palette = w.window.palette;
    auto host = w.platform.host;

    assert(w.window.background is palette.window && w.window.foreground is palette.text);
    assert(button.background is palette.buttonBackground);
    assert(button.borderBrush is palette.buttonBorder);

    // The shadow along the lower edge is three deep, whatever the height.
    auto shadow = cast(GradientPaint) button.borderBrush;
    assert(shadow.length == 3 && shadow.start == Point(0, 1) && shadow.stops.length == 2);

    host.onMouseMove(50, 35);
    assert(button.background is palette.buttonBackgroundHot);
    host.onMouseDown(MouseButton.left, 50, 35);
    assert(button.background is palette.buttonBackgroundPressed);
    assert(button.foreground is palette.buttonTextPressed);
    assert(button.borderBrush is palette.buttonBorderPressed);
    host.onMouseUp(MouseButton.left, 50, 35);
    assert(button.background is palette.buttonBackgroundHot);
    host.onMouseLeave();
    assert(button.background is palette.buttonBackground);

    // The ring is for those who use the keyboard.  It is outside of the button, which
    // stays as big as it was, and is not the button for the mouse.
    auto ring = button.part!Border("ring");
    assert(button.isFocused && !ring.visible);
    button.unfocus();
    host.onKeyDown(Key.tab, ModifierKeys.none, false);
    w.window.updateLayout();
    assert(ring.visible && ring.borderBrush is palette.focus);
    assert(ring.arrangedRect == Rect(-3, -3, 106, 36));
    assert(button.arrangedRect == Rect(20, 20, 100, 30));
    host.onMouseMove(18, 35);
    assert(!button.isMouseOver);
    host.onMouseMove(21, 35);
    assert(button.isMouseOver);

    button.enabled = false;
    assert(button.background is palette.buttonBackgroundDisabled);
    assert(button.foreground is palette.buttonTextDisabled);

    // A background of the program is there in every state.
    auto own = Brush.fromJuice("#ff0000");
    button.background = own;
    assert(button.background is own);
    button.enabled = true;
    host.onMouseMove(50, 35);
    assert(button.isMouseOver && button.background is own);

    // It is as big as its content needs, wherever there is room for more.
    button.clearValue(Element.widthProperty);
    button.clearValue(Element.heightProperty);
    button.content = "OK";
    w.window.updateLayout();
    assert(button.actualWidth > 24 && button.actualWidth < 60);
    assert(button.actualHeight > 12 && button.actualHeight < 40);

    // It is for all the buttons there are.
    auto repeat = new RepeatButton;
    w.window.content = repeat;
    w.window.updateLayout();
    assert(repeat.background is palette.buttonBackground && repeat.part!Border("ring") !is null);
}

/// Runs it with a window of 200 by 100 in the Fluent theme, light and then dark.
private void inFluent(void delegate(TestWindow) what)
{
    Theme.useSystem(SystemColors.init);
    Theme.current = new FluentTheme;
    scope (exit)
    {
        Theme.current = null;
        Theme.mode = ThemeMode.system;
        Theme.systemMayHaveChanged();
    }

    foreach (mode; [ThemeMode.light, ThemeMode.dark])
    {
        Theme.mode = mode;

        withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
            auto w = makeWindow();
            w.window.width = 200;
            w.window.height = 100;
            assert(w.window.palette.isDark == (mode == ThemeMode.dark));
            what(w);
        });
    }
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
    // A toggle button is a button until it is on.
    inFluent((TestWindow w) {
        auto host = w.platform.host;
        auto palette = w.window.palette;

        auto button = new ToggleButton;
        button.content = "Bold";
        button.width = 100;
        button.height = 30;
        button.horizontalAlignment = HorizontalAlignment.left;
        button.verticalAlignment = VerticalAlignment.top;
        w.window.content = button;
        w.window.updateLayout();

        void looks(Brush background, Brush border, Brush text)
        {
            assert(button.background is background && button.borderBrush is border);
            assert(button.foreground is text);
        }

        assert(button.part!Border("ring") !is null && button.padding == Thickness(11, 5, 11, 6));
        looks(palette.buttonBackground, palette.buttonBorder, palette.buttonText);

        host.onMouseMove(50, 15);
        looks(palette.buttonBackgroundHot, palette.buttonBorderHot, palette.buttonTextHot);
        host.onMouseDown(MouseButton.left, 50, 15);
        looks(palette.buttonBackgroundPressed, palette.buttonBorderPressed, palette.buttonTextPressed);
        host.onMouseUp(MouseButton.left, 50, 15);
        assert(button.checked);
        looks(palette.accentHot, palette.accentHot, palette.accentText);
        host.onMouseDown(MouseButton.left, 50, 15);
        looks(palette.accentPressed, palette.accentPressed, palette.accentTextPressed);
        host.onMouseUp(MouseButton.left, 50, 15);
        assert(!button.checked);

        host.onMouseLeave();
        button.checked = true;
        looks(palette.accent, palette.accent, palette.accentText);
        button.enabled = false;
        looks(palette.accentDisabled, palette.of!CheckBox.borderDisabled, palette.accentTextDisabled);
        button.checked = false;
        looks(palette.buttonBackgroundDisabled, palette.buttonBorderDisabled, palette.buttonTextDisabled);
    });
}

/// Goes with a check box or a radio button through all that the mouse can do to it, off and
/// then on, and to where it is disabled.
private void checkColors(TestWindow w, ToggleButton button, Border box, void delegate(bool) turn)
{
    auto host = w.platform.host;
    auto palette = w.window.palette;

    void looks(Brush background, Brush border, Brush text)
    {
        assert(box.background is background && box.borderBrush is border);
        assert(button.foreground is text);
    }

    foreach (on; [false, true])
    {
        turn(on);
        looks(on ? palette.accent : palette.of!CheckBox.background,
              on ? palette.accent : palette.of!CheckBox.border, palette.text);

        host.onMouseMove(10, 16);
        looks(on ? palette.accentHot : palette.of!CheckBox.backgroundHot,
              on ? palette.accentHot : palette.of!CheckBox.borderHot, palette.text);

        // Let go of somewhere else, so that it is no click.
        host.onMouseDown(MouseButton.left, 10, 16);
        looks(on ? palette.accentPressed : palette.of!CheckBox.backgroundPressed,
              on ? palette.accentPressed : palette.of!CheckBox.borderPressed, palette.text);
        host.onMouseMove(190, 90);
        host.onMouseUp(MouseButton.left, 190, 90);
        host.onMouseLeave();

        button.enabled = false;
        looks(on ? palette.accentDisabled : palette.of!CheckBox.backgroundDisabled,
              palette.of!CheckBox.borderDisabled, palette.buttonTextDisabled);
        button.enabled = true;
    }

    turn(false);
}

/// Whether the box, the text and the ring are where they belong.
private void checkPlaces(TestWindow w, ToggleButton button, Border box)
{
    auto host = w.platform.host;
    auto ring = button.part!Border("ring");

    // As high as a button, or as the text if that is higher; the box stays with its first row.
    assert(button.actualHeight == 32 && box.arrangedRect == Rect(0, 6, 20, 20));
    immutable width = button.actualWidth;
    assert(width > 40 && width < 100);

    auto tall = new Border;
    tall.width = 50;
    tall.height = 60;
    button.content = tall;
    w.window.updateLayout();
    assert(button.actualHeight == 76 && button.actualWidth == 82);
    assert(tall.toRootSpace(Point(0, 0)) == Point(28, 8));
    assert(box.arrangedRect == Rect(0, 6, 20, 20));

    button.content = null;
    w.window.updateLayout();
    assert(button.actualWidth == 20 && button.actualHeight == 32);

    button.content = "Files";
    w.window.updateLayout();
    assert(button.actualWidth == width);

    // The ring is for those who use the keyboard.
    host.onFocusChanged(true);
    host.onKeyDown(Key.tab, ModifierKeys.none, false);
    w.window.updateLayout();
    assert(button.isFocused && ring.visible && ring.borderBrush is w.window.palette.focus);
    assert(ring.arrangedRect == Rect(-3, -3, width + 6, 38));
    button.unfocus();
    assert(!ring.visible);
}

private void put(TestWindow w, ToggleButton button)
{
    button.content = "Files";
    button.verticalAlignment = VerticalAlignment.top;
    w.window.content = button;
    w.window.updateLayout();
}

unittest
{
    // A check box with its mark, and the line for what is partly on.
    inFluent((TestWindow w) {
        auto palette = w.window.palette;
        auto files = new CheckBox;
        put(w, files);

        auto box = files.part!Border("box");
        auto mark = files.part!Polygon("mark"), dash = files.part!Border("dash");

        checkPlaces(w, files, box);
        checkColors(w, files, box, (bool on) { files.checked = on; });
        checkColors(w, files, box, (bool on) { files.mixed = on; });

        assert(!mark.visible && !dash.visible);
        files.checked = true;
        assert(mark.visible && !dash.visible && mark.fill is palette.accentText);
        files.mixed = true;
        assert(!mark.visible && dash.visible && dash.background is palette.accentText);

        // In the middle of the box, whatever its size.
        w.window.updateLayout();
        assert(dash.arrangedRect == Rect(4, 8, 10, 2));

        files.enabled = false;
        assert(dash.background is palette.accentTextDisabled && mark.fill is palette.accentTextDisabled);
        files.enabled = true;

        // The text belongs to it as well, and so does what is between the two.
        click(w, 40, 16);
        assert(files.checked && !files.mixed && mark.visible && !dash.visible);
        click(w, 24, 16);
        assert(!files.checked && !mark.visible);
        click(w, 10, 1);
        assert(files.checked);
        click(w, 150, 16);
        assert(files.checked, "but not what is beside it");
    });
}

unittest
{
    // A radio button with its dot, which answers to the mouse.
    inFluent((TestWindow w) {
        auto host = w.platform.host;
        auto palette = w.window.palette;
        auto small = new RadioButton;
        put(w, small);

        auto circle = small.part!Border("circle"), dot = small.part!Border("dot");

        checkPlaces(w, small, circle);
        checkColors(w, small, circle, (bool on) { small.checked = on; });
        assert(circle.cornerRadius == 10);

        void isDot(float size)
        {
            w.window.updateLayout();
            assert(dot.visible && dot.cornerRadius == size / 2);
            assert(dot.arrangedRect == Rect(9 - size / 2, 9 - size / 2, size, size));
        }

        assert(!dot.visible);
        host.onMouseMove(10, 16);
        assert(!dot.visible);
        host.onMouseDown(MouseButton.left, 10, 16);
        isDot(10);
        host.onMouseUp(MouseButton.left, 10, 16);
        assert(small.checked);
        isDot(14);
        host.onMouseLeave();
        isDot(12);
        assert(dot.background is palette.accentText);
        small.enabled = false;
        assert(dot.background is palette.accentTextDisabled);
    });
}

unittest
{
    // With a contrast theme everything is told by its edge or by its filling, also what is on
    // and disabled.
    SystemColors system;
    system.isContrast = true;
    system.window = Color.fromJuice("#000000");
    system.windowText = Color.fromJuice("#ffffff");
    system.button = Color.fromJuice("#000000");
    system.buttonText = Color.fromJuice("#ffff00");
    system.highlight = Color.fromJuice("#00ffff");
    system.highlightText = Color.fromJuice("#000000");
    system.grayText = Color.fromJuice("#00ff00");

    Theme.useSystem(system);
    Theme.current = new FluentTheme;
    scope (exit)
    {
        Theme.current = null;
        Theme.systemMayHaveChanged();
    }

    auto w = makeWindow();
    auto toggle = new ToggleButton;
    auto box = new CheckBox;
    auto radio = new RadioButton;
    auto panel = new StackPanel;
    foreach (ToggleButton button; [toggle, box, radio])
        panel.children.add(button);
    w.window.content = panel;
    w.window.updateLayout();

    foreach (ToggleButton button; [toggle, box, radio])
        foreach (on; [false, true])
            foreach (enabled; [true, false])
            {
                button.checked = on;
                button.enabled = enabled;
                assert(colorOf(button.borderBrush) != system.window);
                assert((colorOf(button.background) != system.window) == (on && enabled));
            }

    assert(colorOf(box.part!Polygon("mark").fill) == system.grayText);
    box.enabled = true;
    assert(colorOf(box.part!Polygon("mark").fill) == system.highlightText);
    assert(colorOf(box.background) == system.highlight);
}

unittest
{
    // A scroll bar is a line until the mouse is there, and takes the same room before
    // and after.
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

        void press(int along) { click(w, down ? 6 : along, down ? along : 6); }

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
        auto thumb = track.thumb;
        auto line = cast(Border) (cast(Border) thumb.visualChildren[0]).child;
        auto back = bar.part!RepeatButton("back");
        auto forward = bar.part!RepeatButton("forward");
        auto backArrow = bar.part!Polygon("backArrow");
        auto forwardArrow = bar.part!Polygon("forwardArrow");

        void isLine()
        {
            assert(bar.background is palette.of!ScrollBar.background);
            assert(backArrow.fill is null && forwardArrow.fill is null);
            assert(line.arrangedRect == rect(0, 4, 36, 4));
        }

        void isWide()
        {
            assert(bar.background is palette.of!ScrollBar.backgroundHot);
            assert(backArrow.fill is palette.of!ScrollBar.arrow && forwardArrow.fill is palette.of!ScrollBar.arrow);
            assert(line.arrangedRect == rect(0, 2, 36, 8));
        }

        assert(bar.arrangedRect == rect(0, 0, 100, 12));
        assert(track.arrangedRect == rect(14, 0, 72, 12));
        assert(thumb.arrangedRect == rect(0, 0, 36, 12));
        assert(line.background is palette.of!ScrollBar.thumb);
        isLine();

        move(50, 1);
        isWide();
        assert(bar.arrangedRect == rect(0, 0, 100, 12));
        assert(back.arrangedRect == rect(0, 0, 14, 12));
        assert(forward.arrangedRect == rect(86, 0, 14, 12));

        // They point away from each other, and are as large as those of Windows.
        foreach (arrow; [backArrow, forwardArrow])
            assert(arrow.visualParent.arrangedRect == rect(4, 2, 6, 8));

        bool isWideAt(Polygon arrow, float along)
        {
            return arrow.containsPoint(down ? Point(1, along) : Point(along, 1));
        }

        assert(!isWideAt(backArrow, 1) && isWideAt(backArrow, 5));
        assert(isWideAt(forwardArrow, 1) && !isWideAt(forwardArrow, 5));

        // The arrows are there for a press that comes before any move, too.
        host.onMouseLeave();
        w.window.updateLayout();
        isLine();
        host.onMouseDown(MouseButton.left, down ? 6 : 95, down ? 95 : 6);
        host.onMouseUp(MouseButton.left, down ? 6 : 95, down ? 95 : 6);
        assert(bar.value == 16);
        bar.value = 0;

        // Everything in it can be hit, and nothing takes the keyboard.
        press(95);
        assert(bar.value == 16);
        press(5);
        assert(bar.value == 0);
        press(80);
        assert(bar.value == 100 && thumb.arrangedRect == rect(36, 0, 36, 12));
        press(16);
        assert(bar.value == 0);
        assert(!back.isFocused && !forward.isFocused && !bar.isFocused);

        // Taken hold of, it stays as it is wherever the mouse goes.
        // The thumb is as wide as the scroll bar for that, whatever it looks like.
        host.onMouseDown(MouseButton.left, down ? 1 : 20, down ? 20 : 1);
        move(38, 90);
        assert(!bar.isMouseOver && bar.isDragging && bar.value == 50);
        isWide();
        host.onMouseUp(MouseButton.left, down ? 90 : 38, down ? 38 : 90);
        w.window.updateLayout();
        isLine();

        // Not too short to be taken hold of, and not there if there is no use for it.
        bar.maximum = 1_000_000;
        w.window.updateLayout();
        assert(down ? thumb.actualHeight == 30 : thumb.actualWidth == 30);
        bar.maximum = 0;
        w.window.updateLayout();
        assert(!thumb.visible);
        bar.maximum = 100;
        assert(thumb.visible);
    }

    inFluent((TestWindow w) {
        check(w, Orientation.vertical);
        check(w, Orientation.horizontal);
    });
}

unittest
{
    // The scroll bars of a viewer lie over its content, which does not notice them.
    inFluent((TestWindow w) {
        auto host = w.platform.host;
        auto palette = w.window.palette;

        auto sheet = new Border;
        sheet.width = 50;
        sheet.height = 40;

        auto viewer = new ScrollViewer;
        viewer.horizontalBar = ScrollBarMode.asNeeded;
        viewer.content = sheet;
        w.window.content = viewer;
        w.window.updateLayout();

        auto down = viewer.part!ScrollBar("down");
        auto across = viewer.part!ScrollBar("across");

        void resize(float width, float height)
        {
            sheet.width = width;
            sheet.height = height;
            w.window.updateLayout();
        }

        assert(!down.visible && !across.visible);
        assert(viewer.viewport == Size(200, 100));

        resize(50, 300);
        assert(down.visible && !across.visible && viewer.viewport == Size(200, 100));
        assert(down.arrangedRect == Rect(188, 0, 12, 100));

        resize(400, 40);
        assert(!down.visible && across.visible && viewer.viewport == Size(200, 100));
        assert(across.arrangedRect == Rect(0, 88, 200, 12));

        // Both of them, and the corner is free.
        resize(400, 300);
        assert(down.visible && across.visible && viewer.viewport == Size(200, 100));
        assert(down.arrangedRect == Rect(188, 0, 12, 88));
        assert(across.arrangedRect == Rect(0, 88, 188, 12));

        // They say where it is, and it goes where they say.
        viewer.offset = Point(20, 30);
        assert(down.value == 30 && down.maximum == 200 && down.viewport == 100);
        assert(across.value == 20 && across.maximum == 200 && across.viewport == 200);
        w.window.updateLayout();
        click(w, 194, 80);
        assert(viewer.offset == Point(20, 46) && down.value == 46);
        click(w, 180, 94);
        assert(viewer.offset == Point(36, 46) && across.value == 36);

        // What a control can have around it.
        viewer.padding = Thickness(10);
        viewer.borderThickness = Thickness(1);
        w.window.updateLayout();
        assert(viewer.viewport == Size(178, 78));
        assert(down.actualWidth == 12 && down.actualHeight == 86);

        // The ring is for those who use the keyboard, and within: outside there is often
        // nothing but the edge of the window.
        auto ring = viewer.part!Border("ring");
        viewer.isTabStop = true;
        click(w, 50, 50);
        assert(viewer.isFocused && !ring.visible);
        viewer.unfocus();
        host.onKeyDown(Key.tab, ModifierKeys.none, false);
        w.window.updateLayout();
        assert(viewer.isFocused && ring.visible && ring.borderBrush is palette.focus);
        assert(ring.arrangedRect == Rect(0, 0, 200, 100));
        assert(w.window.hitTest(Point(1, 50)) !is ring);
    });
}

unittest
{
    // Dark or light can be changed with everything as it is.
    inFluent((TestWindow w) {
        auto sheet = new Border;
        sheet.height = 300;
        auto viewer = new ScrollViewer;
        viewer.content = sheet;
        w.window.content = viewer;
        viewer.offset = Point(0, 50);
        w.window.updateLayout();

        auto down = viewer.part!ScrollBar("down");
        immutable was = w.window.palette.isDark;
        Theme.mode = was ? ThemeMode.light : ThemeMode.dark;
        scope (exit) Theme.mode = was ? ThemeMode.dark : ThemeMode.light;
        w.window.updateLayout();

        assert(w.window.palette.isDark != was);
        assert(viewer.part!ScrollBar("down") is down && viewer.offset == Point(0, 50));
        assert(down.background is w.window.palette.of!ScrollBar.background);
    });
}
