module cherry.ui.themes.aero_test;

/// The tests of the theme of Windows 7, which need a window.

version (unittest):

import cherry.platform : SystemColors;
import cherry.platform.render : Color, DashStyle, Rect, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.buttonbase : ButtonBase;
import cherry.ui.controls.checkbox : CheckBox;
import cherry.ui.controls.grid : Grid;
import cherry.ui.controls.polygon : Polygon;
import cherry.ui.controls.radiobutton : RadioButton;
import cherry.ui.controls.repeatbutton : RepeatButton;
import cherry.ui.controls.togglebutton : ToggleButton;
import cherry.ui.element;
import cherry.ui.input : Key, ModifierKeys, MouseButton;
import cherry.ui.media.brush : Brush;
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
    static foreach (Owner; AliasSeq!(AeroTheme, CheckBox))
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
        assert(ring.visible && ring.borderBrush is palette.focus && ring.borderDash == DashStyle.dot);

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

unittest
{
    // A contrast theme has no light and no shadows, and what matters is still to be seen.
    SystemColors system;
    system.isContrast = true;
    system.window = system.button = Color.black;
    system.windowText = system.buttonText = Color.white;

    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto colors = palette.of!AeroTheme;
        auto button = new Button;
        show(w, button);

        static foreach (name; AliasSeq!("innerBorder", "topShadow", "leftShadow", "inside",
                                        "insideBorder", "halo", "mixedBorder", "shine", "dotBorder"))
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

        w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
        assert(button.part!Border("ring").visible);
        assert(button.part!Border("ring").borderBrush is palette.focus && palette.focus !is null);
        assert(button.borderBrush is palette.controlBorder && palette.controlBorder !is null);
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
