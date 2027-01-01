module cherry.ui.theme_test;

/*
 * The tests of themes, which need a window, some controls and markup: modules that
 * theme.d must not import.
 */

version (unittest):

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.obj : ValueOrigin;
import cherry.platform : SystemColors;
import cherry.platform.render : Color, SolidPaint, Thickness;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.button : Button;
import cherry.ui.controls.buttonbase : ButtonBase;
import cherry.ui.controls.checkbox : CheckBox;
import cherry.ui.controls.contentpresenter : ContentPresenter;
import cherry.ui.controls.control : Control;
import cherry.ui.controls.scrollbar : ScrollBar;
import cherry.ui.controls.stackpanel : StackPanel;
import cherry.ui.controls.textblock : TextBlock;
import cherry.ui.element : Element;
import cherry.ui.media.brush : Brush, SolidColorBrush;
import cherry.ui.palette : like, Palette;
import cherry.ui.style : Style, StyleFor;
import cherry.ui.templates : Template;
import cherry.ui.testing : makeWindow;
import cherry.ui.theme;
import cherry.ui.window : Window;

private:

/// Light grey or dark grey, with green letters.
class PlainTheme : Theme
{
    this()
    {
        mixin(JuiceCompiler.loadFromText(`PlainTheme {
            light: { window: "#ffffff", control: "#eeeeee", controlHot: "#dddddd" },
            dark: { window: "#000000", control: "#333333", controlHot: "#444444" },

            Style { target: Window, background: @palette.window }
            Style {
                target: ButtonBase,
                background: @palette.control,
                foreground: "#00ff00",
                padding: 3,
                template: Template {
                    Border { background: @background, ContentPresenter { margin: @padding } }
                }
                State { when: @isMouseOver, background: @palette.controlHot }
            }
        }`, "theme.juice", __LINE__));
    }
}

Color colorOf(Brush brush)
{
    return (cast(SolidPaint) brush).color;
}

Color hex(string color)
{
    return Color.fromJuice(color);
}

/// Puts everything that belongs to the thread back when a test is over.
struct Settings
{
    @disable this(this);

    static Settings of(SystemColors system, Theme theme = null)
    {
        Theme.useSystem(system);
        Theme.current = theme;
        return Settings(true);
    }

    ~this()
    {
        if (!_isSet)
            return;

        Theme.current = null;
        Theme.mode = ThemeMode.system;
        Theme.systemMayHaveChanged();
    }

    private bool _isSet;
}

unittest
{
    // The weakest there is but the defaults: whatever anybody says goes first, and
    // where that is taken back the theme is there again.
    auto settings = Settings.of(SystemColors.init, new PlainTheme);
    auto w = makeWindow();
    auto button = new Button;
    auto plain = button.background;
    w.window.content = button;
    w.window.updateLayout();

    assert(plain is null, "outside of a window there is no theme");
    assert(w.window.theme is Theme.current && button.theme is Theme.current);
    assert(w.window.background.colorOf == Color.white);
    assert(button.background.colorOf == hex("#eeeeee") && button.padding == Thickness(3));
    assert(button.valueOrigin(Control.backgroundProperty) == ValueOrigin.theme);
    assert(button.visualChildCount == 1 && cast(Border) button.visualChild(0) !is null);

    auto style = new StyleFor!Button;
    style.padding = Thickness(5);
    w.window.styles.add(style);
    assert(button.padding == Thickness(5) && button.background.colorOf == hex("#eeeeee"));

    button.padding = Thickness(7);
    assert(button.padding == Thickness(7));
    button.clearValue(Control.paddingProperty);
    w.window.styles.clear();
    assert(button.padding == Thickness(3));

    // A state of the theme is no stronger than the theme.
    w.platform.host.onMouseMove(5, 5);
    assert(button.isMouseOver && button.background.colorOf == hex("#dddddd"));
    auto own = new SolidColorBrush(Color.rgb(1, 0, 0));
    button.background = own;
    assert(button.background is own);
    button.clearValue(Control.backgroundProperty);
    assert(button.background.colorOf == hex("#dddddd"));

    // And it stays behind in the window.
    button.detach();
    assert(button.theme is null && button.background is null && button.padding == Thickness(12, 5));
}

unittest
{
    // The look for all windows at once, while they are there.
    auto theme = new PlainTheme;
    auto settings = Settings.of(SystemColors.init, theme);
    auto one = makeWindow(), two = makeWindow();
    auto button = new Button;
    one.window.content = button;
    one.window.updateLayout();

    auto top = button.visualChild(0);
    assert(!one.platform.dark && !two.platform.dark);

    // Another mode is another palette and nothing else.
    Theme.mode = ThemeMode.dark;
    assert(one.window.background.colorOf == Color.black && two.window.background.colorOf == Color.black);
    assert(button.background.colorOf == hex("#333333"));
    assert(one.platform.dark && two.platform.dark, "the title bars as well");
    one.window.updateLayout();
    assert(button.visualChild(0) is top);

    // The palettes are the same ones every time.
    auto dark = button.palette;
    Theme.mode = ThemeMode.light;
    auto light = button.palette;
    Theme.mode = ThemeMode.dark;
    assert(button.palette is dark && dark !is light && dark is theme.palette);

    // Another theme, which here has nothing to say.
    Theme.current = new Theme;
    assert(button.background is null && button.palette is null);
    assert(!one.platform.dark);
    one.window.updateLayout();
    assert(button.visualChildCount == 0, "it draws itself");

    Theme.current = theme;
    assert(button.background.colorOf == hex("#333333"));

    // A window that is gone has no part in it any more.
    two.window.close();
    Theme.mode = ThemeMode.light;
    assert(two.platform.dark && !one.platform.dark);
}

unittest
{
    // What the user sets in the system is followed, unless the program has its own
    // idea of light and dark.
    SystemColors system;
    system.accentOnLight = hex("#112233");
    system.accentOnDark = hex("#ddeeff");
    auto settings = Settings.of(system, new PlainTheme);
    auto w = makeWindow();

    assert(!w.window.palette.isDark);
    assert(w.window.palette.accent.colorOf == hex("#112233"));
    assert(w.window.palette.accentText.colorOf == Color.white);

    // The same colour for the mouse, with something of the window in it.
    immutable hot = w.window.palette.accentHot.colorOf, pressed = w.window.palette.accentPressed.colorOf;
    assert(hot == Color(hex("#112233").r, hex("#112233").g, hex("#112233").b, 0.9f));
    assert(pressed.g == hot.g && pressed.a == 0.8f);

    system.isDark = true;
    Theme.useSystem(system);
    assert(w.window.palette.isDark && w.window.palette.accent.colorOf == hex("#ddeeff"));
    assert(w.window.palette.accentText.colorOf == Color.black);

    Theme.mode = ThemeMode.light;
    assert(!w.window.palette.isDark && w.window.palette.accent.colorOf == hex("#112233"));

    // A contrast theme is there because somebody needs it, whatever the program thinks.
    system.isContrast = true;
    system.window = hex("#2d3236");
    system.windowText = hex("#ffffff");
    system.button = hex("#010203");
    system.buttonText = hex("#ffee32");
    system.highlight = hex("#00ffff");
    system.highlightText = hex("#101010");
    system.grayText = hex("#a6a6a6");
    Theme.useSystem(system);
    assert(w.window.background.colorOf == hex("#2d3236") && w.window.palette.isDark);
    assert(w.window.palette.control.colorOf == hex("#010203"));
    assert(w.window.palette.isWhole);

    // Under the mouse and pressed are two things, and both can be told from the window.
    with (w.window.palette)
    {
        assert(controlHot.colorOf == system.highlightText && controlBorderHot.colorOf == system.highlight);
        assert(controlTextHot.colorOf == system.highlight);
        assert(controlPressed.colorOf == system.highlight && controlBorderPressed.colorOf == system.highlight);
        assert(controlTextPressed.colorOf == system.highlightText);
    }

    // The controls find theirs among these.
    auto check = w.window.palette.of!CheckBox;
    assert(check.background.colorOf == system.button && check.border.colorOf == system.buttonText);
    assert(check.backgroundHot.colorOf == system.highlightText && check.borderHot.colorOf == system.highlight);
    assert(check.backgroundPressed.colorOf == system.highlight && check.borderPressed.colorOf == system.highlight);
    assert(check.backgroundDisabled.colorOf == system.window && check.borderDisabled.colorOf == system.grayText);

    auto bar = w.window.palette.of!ScrollBar;
    assert(bar.background is null && bar.backgroundHot.colorOf == system.window);
    assert(bar.thumb.colorOf == system.buttonText && bar.arrow.colorOf == system.buttonText);

    // Nothing has changed, so nobody hears of it.
    auto palette = w.window.palette;
    Theme.useSystem(system);
    assert(w.window.palette is palette);

    // One palette serves both modes when there is no other.
    auto single = new Theme;
    single.light = Brush.fromJuice("#abcdef").painted;
    system.isContrast = false;
    Theme.useSystem(system);
    Theme.mode = ThemeMode.dark;
    w.window.theme = single;
    assert(w.window.palette.window.colorOf == hex("#abcdef"));
}

Palette painted(Brush window)
{
    auto palette = new Palette;
    palette.window = window;
    return palette;
}

/// Whether the buttons in this place have the colours of the theme.
bool isColoredBy(Element element, Theme theme)
{
    return element.palette.control is theme.palette.control;
}

unittest
{
    // A theme for a part of a window, and none for another.
    auto outer = new PlainTheme, inner = new PlainTheme;
    auto settings = Settings.of(SystemColors.init, outer);
    auto w = makeWindow();

    auto all = new StackPanel, corner = new StackPanel, bare = new StackPanel;
    auto first = new Button, second = new Button, third = new Button;
    all.children.add(first);
    all.children.add(corner);
    all.children.add(bare);
    corner.children.add(second);
    bare.children.add(third);

    corner.theme = inner;
    bare.theme = null;
    w.window.content = all;
    w.window.updateLayout();

    assert(second.isColoredBy(inner) && first.isColoredBy(outer));
    assert(third.background is null && third.visualChildCount == 0);
    assert(third.isColoredBy(outer), "without a theme there still are the colours");

    // Both go along with the mode.
    Theme.mode = ThemeMode.dark;
    assert(first.isColoredBy(outer) && second.isColoredBy(inner));
    assert(second.background.colorOf == hex("#333333"));

    // The one with a theme of its own does not care for another one of the window.
    Theme.current = new Theme;
    assert(first.background is null && second.background.colorOf == hex("#333333"));
    corner.clearValue(Element.themeProperty);
    assert(second.background is null && second.palette is null);

    // A dark corner is a theme with dark colours only.
    Theme.current = outer;
    Theme.mode = ThemeMode.light;
    auto night = new PlainTheme;
    night.light = null;
    corner.theme = night;
    assert(second.background.colorOf == hex("#333333") && first.background.colorOf == hex("#eeeeee"));
    assert(!w.platform.dark);

    // The same theme as the one around it, and then the window gets another.
    corner.theme = outer;
    Theme.current = inner;
    assert(second.isColoredBy(outer) && second.theme is outer);
    Theme.current = outer;

    // And the other way about, taking it back while nothing else changes.
    corner.clearValue(Element.themeProperty);
    Theme.current = inner;
    assert(second.isColoredBy(inner) && second.theme is inner);

    // Somebody who was not there when the mode changed.
    corner.theme = outer;
    corner.detach();
    Theme.mode = ThemeMode.dark;
    assert(second.background.colorOf == hex("#eeeeee"));
    all.children.add(corner);
    assert(second.background.colorOf == hex("#333333"));
}

unittest
{
    // A few colours of its own lie over those of the theme, in either mode.
    auto theme = new PlainTheme;
    auto settings = Settings.of(SystemColors.init, theme);
    auto w = makeWindow();
    auto button = new Button;
    auto red = new Palette;
    red.controlHot = Brush.fromJuice("#ff0000");
    button.palette = red;
    w.window.content = button;
    w.window.updateLayout();

    assert(button.background.colorOf == hex("#eeeeee"));
    Theme.mode = ThemeMode.dark;
    assert(button.background.colorOf == hex("#333333"));
    w.platform.host.onMouseMove(5, 5);
    assert(button.background.colorOf == hex("#ff0000"));

    button.palette = null;
    assert(button.background.colorOf == hex("#444444") && button.palette is theme.palette);
}

/// A control that neither Cherry nor its themes have heard of.
class Rating : Control
{
    static struct Colors
    {
        @like("accent")       Brush star;
        @like("controlBorder") Brush empty;
        Brush glow;
    }

    this()
    {
        mixin(JuiceCompiler.loadFromText(`Rating {
            style: {
                background: @palette.Rating.star,
                foreground: @palette.Rating.empty,
                State { when: @isMouseOver, borderBrush: @palette.Rating.glow }
                template: {
                    Border => box {
                        background: @background,
                        borderBrush: @borderBrush,
                        palette: { Rating.glow: "#00ff00" },
                        Border => inner { height: 20 }
                    }
                    State { when: @isEnabled, inner.background: @box.palette.Rating.glow }
                }
            }
        }`, "rating.juice", __LINE__));
    }
}

/// A theme that has, with a colour that is of use to nobody but itself.
class StarTheme : Theme
{
    static struct Colors
    {
        Brush gloss;
    }

    this()
    {
        mixin(JuiceCompiler.loadFromText(`StarTheme {
            light: {
                window: "#ffffff",
                controlBorder: "#808080",
                Rating.star: "#ffaa00",
                Rating.glow: "#ffeecc",
                StarTheme.gloss: SolidColorBrush { color: "#abcdef" }
            },
            dark: { window: "#000000", Rating.star: "#aa5500" },

            Style { target: Window, background: @palette.StarTheme.gloss }
        }`, "stars.juice", __LINE__));
    }
}

/// Markup of a program.
class Page(string markup) : StackPanel
{
    Rating first, second;
    Brush  brush;
    double size = 0;

    void load()()
    {
        mixin(JuiceCompiler.loadFromText(markup, "page.juice", __LINE__));
    }

    this()
    {
        load();
    }
}

unittest
{
    // A control of somebody else has its colours in every theme.
    SystemColors system;
    system.accentOnLight = hex("#112233");
    auto settings = Settings.of(system, new PlainTheme);
    auto w = makeWindow();
    auto page = new Page!`{
        Rating => first {}
        Rating => second { palette: { Rating.star: "#ff0000", accent: "#0000ff" } }
        brush: second.palette.Rating.star
    }`;
    auto first = page.first, second = page.second;
    w.window.content = page;
    w.window.updateLayout();

    // One that does not know it has an accent for the stars, and nothing that glows.
    assert(first.background is w.window.palette.accent && first.background.colorOf == hex("#112233"));
    assert(first.foreground is w.window.palette.controlBorder);
    w.platform.host.onMouseMove(5, 5);
    assert(first.isMouseOver && first.borderBrush is null);

    // One that does says what they are.
    w.window.theme = new StarTheme;
    assert(first.background.colorOf == hex("#ffaa00") && first.foreground.colorOf == hex("#808080"));
    assert(first.borderBrush.colorOf == hex("#ffeecc"));
    assert(w.window.background.colorOf == hex("#abcdef"));

    Theme.mode = ThemeMode.dark;
    assert(first.background.colorOf == hex("#aa5500") && first.borderBrush is null);
    assert(w.window.background is null);

    // What the program says of this one goes before both, and is read like anything else.
    assert(second.background.colorOf == hex("#ff0000") && page.brush is second.background);
    second.palette = null;
    assert(second.background is first.background);

    // So does a part that has colours of its own for what is in it.
    auto box = cast(Border) first.visualChild(0), inner = cast(Border) box.child;
    assert(inner.background.colorOf == hex("#00ff00"));

    // In a contrast theme there is nothing of what the theme has thought up.
    system.isContrast = true;
    system.highlight = hex("#1aebff");
    Theme.useSystem(system);
    assert(first.background.colorOf == hex("#1aebff") && first.borderBrush is null);
    assert(w.window.background is null);
}

unittest
{
    // What the build refuses, each beside the nearest thing that it does not.
    enum builds(string markup) = __traits(compiles, (new Page!markup).load());

    // In a palette.
    static assert( builds!`{ palette: { Rating.star: "#ff0000" } }`);
    static assert(!builds!`{ palette: { Rating.stra: "#ff0000" } }`);
    static assert(!builds!`{ palette: { Button.star: "#ff0000" } }`);
    static assert(!builds!`{ palette: { Ratign.star: "#ff0000" } }`);
    static assert(!builds!`{ palette: { Rating.star: 5 } }`);
    static assert(!builds!`{ palette: { Rating.star: { color: "#ff0000" } } }`);
    static assert(!builds!`{ palette: { Rating.star: @background } }`);
    static assert(!builds!`{ palette: { Rating.star: SolidColorBrush { color: @tint } } }`);

    // Bound to, read once, and in a style and a template.
    static assert( builds!`{ Rating { background: @palette.Rating.star } }`);
    static assert(!builds!`{ Rating { background: @palette.Rating.stra } }`);
    static assert(!builds!`{ Rating { background: @palette.Button.star } }`);
    static assert(!builds!`{ Rating { background: @palette.Ratign.star } }`);
    static assert(!builds!`{ Rating { width: @palette.Rating.star } }`);
    static assert(!builds!`{ Rating { background: @@palette.Rating.star } }`);
    static assert(!builds!`{ Rating { background: @@palette.accent } }`);
    static assert( builds!`{ Rating { background: @@second.background } }`);

    static assert( builds!`{ Rating { background: palette.Rating.star } }`);
    static assert(!builds!`{ Rating { background: palette.Rating.stra } }`);

    static assert( builds!`{ Rating { style: { background: @palette.Rating.star } } }`);
    static assert(!builds!`{ Rating { style: { background: @palette.Rating.stra } } }`);
    static assert(!builds!`{ Rating { style: { background: @palette.Button.star } } }`);

    static assert( builds!`{ Rating { template: { Border { background: @palette.Rating.star } } } }`);
    static assert(!builds!`{ Rating { template: { Border { background: @palette.Rating.stra } } } }`);

    // Only what stays as it is keeps anything for others.
    static assert(!builds!`{ Rating { background: @second.Rating.star } }`);
}

unittest
{
    // One palette for the windows of several threads.  Each of these has a theme of its
    // own, and all of them paint with the same brushes.
    import core.thread : Thread;
    import cherry.core.threading.testing : releaseAmbientDispatcher;
    import cherry.platform.render : RecordingContext;

    auto shared_ = new Palette;
    shared_.window = Brush.fromJuice("#123456");
    shared_.control = Brush.fromJuice("#654321");
    shared_.controlHot = Brush.fromJuice("#abcdef");
    shared_.freeze();

    static void show(Palette palette)
    {
        // Of the thread, and gone with it.
        scope (exit) releaseAmbientDispatcher();

        auto theme = new PlainTheme;
        theme.light = palette;
        Theme.useSystem(SystemColors.init);
        Theme.current = theme;

        auto w = makeWindow();
        auto button = new Button;
        w.window.content = button;
        w.window.updateLayout();

        // What the theme adds to it comes from the system, and is there as well.
        assert(button.palette !is palette && button.palette.accent !is null);
        assert(w.window.background is palette.window);

        foreach (i; 0 .. 100)
        {
            immutable isHot = i % 2 == 1;
            w.platform.host.onMouseMove(isHot ? 5 : -5, 5);
            assert(button.background is (isHot ? palette.controlHot : palette.control));

            auto context = new RecordingContext;
            w.window.renderSubtree(context);

            size_t found;
            foreach (ref entry; context.entries)
                found += entry.color == button.background.colorOf;
            assert(found == 1);
        }
    }

    Thread[] threads;
    foreach (i; 0 .. 3)
        threads ~= new Thread({ show(shared_); });
    foreach (thread; threads)
        thread.start();
    foreach (thread; threads)
        thread.join();

    assert(shared_.accent is null, "nothing of all that has changed it");
}

unittest
{
    // The parts of a template have the look of the control and not one of their own,
    // apart from those that are controls.
    auto theme = new Theme;
    auto texts = new StyleFor!TextBlock;
    texts.fontSize = 30;
    auto buttons = new StyleFor!Button;
    buttons.padding = Thickness(9);
    theme.styles.add(texts);
    theme.styles.add(buttons);

    auto settings = Settings.of(SystemColors.init, theme);
    auto w = makeWindow();
    auto text = new TextBlock, caption = new Button;
    caption.content = "Text";
    auto panel = new StackPanel;
    panel.children.add(text);
    panel.children.add(caption);
    w.window.content = panel;
    w.window.updateLayout();

    assert(text.fontSize == 30);
    auto inside = cast(TextBlock) caption.visualChild(0);
    assert(inside !is null && inside.fontSize != 30);
    assert(caption.padding == Thickness(9));
}

unittest
{
    // It is filled in and then used, and not the other way about.
    import std.exception : assertThrown;

    auto theme = new PlainTheme;
    auto more = new StyleFor!Window;
    theme.styles.add(more);
    theme.styles.remove(theme.styles.length - 1);

    auto settings = Settings.of(SystemColors.init, theme);
    auto w = makeWindow();
    immutable count = theme.styles.length;

    assertThrown(theme.styles.add(more));
    assertThrown(theme.styles.remove(0));
    assertThrown(theme.styles.clear());
    assertThrown(theme.styles[0] = more);
    assertThrown(theme.light = new Palette);
    assertThrown(theme.dark = null);
    assert(theme.styles.length == count && theme.light !is null);
}

unittest
{
    // Nobody keeps an element alive that was in a window with a theme.
    import core.memory : GC;

    static size_t s_gone;
    static class Passing : Button
    {
        ~this() { ++s_gone; }
    }

    static void pass(Window window)
    {
        auto panel = new StackPanel;
        foreach (i; 0 .. 50)
            panel.children.add(new Passing);

        window.content = panel;
        window.updateLayout();
        Theme.mode = ThemeMode.dark;
        Theme.mode = ThemeMode.light;
        window.content = null;
        window.updateLayout();
    }

    auto settings = Settings.of(SystemColors.init, new PlainTheme);
    auto w = makeWindow();

    foreach (i; 0 .. 4)
        pass(w.window);

    // A pointer left behind on the stack can still hold one panel with all that is in
    // it, but not all four.
    GC.collect();
    assert(s_gone >= 100);
}
