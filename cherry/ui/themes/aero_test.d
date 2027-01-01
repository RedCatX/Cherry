module cherry.ui.themes.aero_test;

/// The tests of the theme of Windows 7, which need a window.

version (unittest):

import cherry.platform : SystemColors;
import cherry.platform.render : Color, DashStyle, Rect, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.buttonbase : ButtonBase;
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

    static foreach (color; AeroTheme.Colors.tupleof)
        assert(__traits(getMember, theme.light.of!AeroTheme, __traits(identifier, color)) !is null,
               __traits(identifier, color));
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

unittest
{
    // A contrast theme has no light and no shadows, and what matters is still to be seen.
    SystemColors system;
    system.isContrast = true;
    system.window = system.button = Color.black;
    system.windowText = system.buttonText = Color.white;

    inAero((TestWindow w) {
        auto palette = w.window.palette;
        auto button = new Button;
        show(w, button);

        static foreach (color; AeroTheme.Colors.tupleof)
            assert(__traits(getMember, palette.of!AeroTheme, __traits(identifier, color)) is null);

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
