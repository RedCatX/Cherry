module cherry.ui.themes.fluent_test;

/// The tests of the Fluent theme, which need a window.

version (unittest):

import cherry.platform : SystemColors;
import cherry.platform.render : Color, GradientPaint, Point, Rect, SolidPaint, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.repeatbutton : RepeatButton;
import cherry.ui.element;
import cherry.ui.input : Key, ModifierKeys, MouseButton;
import cherry.ui.media.brush : Brush;
import cherry.ui.palette : Palette;
import cherry.ui.testing : makeWindow;
import cherry.ui.theme;
import cherry.ui.themes.fluent;

private Color colorOf(Brush brush)
{
    return (cast(SolidPaint) brush).color;
}

unittest
{
    // The two palettes have every colour, apart from the ones the user picks.
    auto theme = new FluentTheme;

    foreach (palette; [theme.light, theme.dark])
        static foreach (name; Palette.names)
            static if (name != "accent" && name != "accentText")
                assert(__traits(getMember, palette, name) !is null, name);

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
