module cherry.ui.theme;

/*
 * No control may be imported here.  Every element looks at its theme, and window.d
 * at the one in force, so a theme that has something to say about buttons is in a
 * module above both; see useByDefault for how it gets here all the same.
 */

import cherry.core.juice.convert : juiceContent;
import cherry.core.threading : DispatcherObject;
import cherry.platform : SystemColors, systemColors;
import cherry.platform.render : Color;
import cherry.ui.media.brush : Brush, SolidColorBrush;
import cherry.ui.palette : Palette;
import cherry.ui.style : Styles;

/// Which of its palettes a theme uses.
enum ThemeMode
{
    /// The one the user has set for all applications.
    system,
    light,
    dark
}

/**
 * What everything looks like that nobody has said anything about: a style for each
 * class of controls, and the colours for them.
 *
 * ---
 * Theme {
 *     light: Palette { window: "#fafafa", buttonBackground: "#ffffff" },
 *     dark: Palette { window: "#202020", buttonBackground: "#333333" },
 *
 *     Style {
 *         target: Button,
 *         background: @palette.buttonBackground
 *     }
 * }
 * ---
 *
 * Its styles are weaker than anything the program says, the styles of a window
 * included, and are there again wherever the program says nothing any more.  A
 * control takes the one for its class or for the nearest class above; the parts of a
 * template have none unless they are controls themselves.
 *
 * **Windows take the theme in force**, which is the one of Windows 11 to begin with:
 * ---
 * Theme.current = new MyTheme;         // another one, for all windows
 * Theme.mode = ThemeMode.dark;         // the same one in the dark
 * window.theme = new MyTheme;          // for this window only
 * ---
 * Either can be changed at any time.  A new theme builds the controls anew.  A new
 * mode only replaces the palette, and so does a change of the colours in the settings
 * of the system, which is followed by itself.
 *
 * **Without styles and palettes** it is a theme as well: `new Theme` leaves everything
 * to the program, and a control it says nothing about draws itself.
 *
 * It can be filled in until it is used, and serves any number of windows of its
 * thread.
 */
@juiceContent("styles")
class Theme : DispatcherObject
{
   /**
    * The theme of all windows that have not been given one: what was put here, and
    * otherwise the default one.  Null when there is none, which is so in a program
    * that imports none.
    *
    * For the windows of this thread, as everything in a theme belongs to one.
    * Putting null here goes back to the default.
    */
    static @property Theme current()
    {
        if (s_current is null && s_default !is null)
            s_current = s_default();

        return s_current;
    }

    /// ditto
    static @property void current(Theme value)
    {
        s_current = value;
        tellFollowers();
    }

    /// Whether the windows of this thread are light or dark, or what the system says.
    static @property ThemeMode mode()
    {
        return s_mode;
    }

    /// ditto
    static @property void mode(ThemeMode value)
    {
        if (s_mode == value)
            return;

        s_mode = value;
        settingsChanged();
    }

    /// One style for each class of controls that is to have one.
    final @property Styles styles()
    {
        return _styles;
    }

    this()
    {
        _styles = new Styles(null, &verifyOpen);
    }

   /**
    * The colours for light windows and for dark ones.  With one of them only, that
    * one is for both.
    *
    * What is left open comes from the system: `accent`, `accentHot`, `accentPressed` and
    * `accentText`.
    */
    final @property Palette light() pure nothrow @nogc
    {
        return _light;
    }

    /// ditto
    final @property void light(Palette value)
    {
        verifyOpen();
        _light = value;
    }

    /// ditto
    final @property Palette dark() pure nothrow @nogc
    {
        return _dark;
    }

    /// ditto
    final @property void dark(Palette value)
    {
        verifyOpen();
        _dark = value;
    }

   /**
    * The colours as they are to be now: the ones for the mode, or those of the
    * contrast theme when the user has one on.  Null for a theme without colours.
    */
    final @property Palette palette()
    {
        use();

        if (_revision != s_revision)
        {
            _palette = choose();
            _revision = s_revision;
        }

        return _palette;
    }

package(cherry.ui):
   /*
    * Sets which theme there is without anybody choosing one.  For the module of that
    * theme, which calls this before main, as this one cannot import it.
    */
    static void useByDefault(Theme function() make) nothrow @nogc
    {
        s_default = make;
    }

   /*
    * Has a window told whenever another theme is in force or the colours of the
    * themes have changed.  Until it says that it is gone, it is kept in memory.
    */
    static void follow(void delegate() changed)
    {
        s_followers ~= changed;
    }

    /// ditto
    static void unfollow(void delegate() changed)
    {
        void delegate()[] others;

        foreach (follower; s_followers)
            if (follower !is changed)
                others ~= follower;

        s_followers = others;
    }

    /// To be called when a window hears that the colours of the system may have
    /// changed.
    static void systemMayHaveChanged()
    {
        useSystem(systemColors());
    }

    /// What the system says; for tests, which want colours they chose.
    static void useSystem(SystemColors colors)
    {
        if (s_isRead && colors == s_system)
            return;

        readSystem(colors);
        settingsChanged();
    }

    /// From now on it stays as it is.
    final void use() pure nothrow @nogc
    {
        _inUse = true;
    }

private:
    static void readSystem(SystemColors colors)
    {
        s_system = colors;
        s_isRead = true;

        // Made of the former colours.
        s_accents[] = null;
        s_contrast = null;
    }

    static void settingsChanged()
    {
        ++s_revision;
        tellFollowers();
    }

    static void tellFollowers()
    {
        // Whoever hears of it may open a window or close one.
        foreach (follower; s_followers.dup)
            follower();
    }

    void verifyOpen()
    {
        verifyAccess();

        if (_inUse)
            throw new Exception("A theme cannot be changed once it is used.");
    }

    Palette choose()
    {
        if (!s_isRead)
            readSystem(systemColors());

        immutable isDark = s_mode == ThemeMode.dark
                           || (s_mode == ThemeMode.system && s_system.isDark);

        auto own = isDark ? _dark : _light;
        if (own is null)
            own = isDark ? _light : _dark;

        if (own is null)
            return null;

        // The same objects until the system says something else: two themes and two
        // modes share them, and switching back and forth makes nothing new.
        if (s_system.isContrast)
        {
            if (s_contrast is null)
                s_contrast = contrast(s_system);

            return s_contrast;
        }

        immutable shade = own.isDark;

        if (s_accents[shade] is null)
            s_accents[shade] = accents(s_system, shade);

        return own.over(s_accents[shade]);
    }

    /// What the user has picked, in the shade that suits the window.
    static Palette accents(ref const SystemColors system, bool isDark)
    {
        immutable accent = isDark ? system.accentOnDark : system.accentOnLight;

        // A little of the window comes through under the mouse, and more when pressed.
        Brush faded(float opacity)
        {
            return solid(Color(accent.r, accent.g, accent.b, accent.a * opacity));
        }

        auto palette = new Palette;
        palette.accent = solid(accent);
        palette.accentHot = faded(0.9f);
        palette.accentPressed = faded(0.8f);
        palette.accentText = solid(isDark ? Color.black : Color.white);
        return palette;
    }

   /*
    * The colours of a contrast theme, which has seven and means them to be used for
    * what they are for.  So it is the same palette in every theme.  Who has which
    * is taken from the Fluent theme of WPF, but for what stands out: that has always the
    * two that are sure to be told apart, whatever the mouse does.
    */
    static Palette contrast(ref const SystemColors system)
    {
        auto window = solid(system.window);
        auto text = solid(system.windowText);
        auto highlight = solid(system.highlight);
        auto highlightText = solid(system.highlightText);
        auto buttonText = solid(system.buttonText);
        auto grayText = solid(system.grayText);

        auto palette = new Palette;

        palette.window = window;
        palette.text = text;
        palette.accent = highlight;
        palette.accentHot = highlight;
        palette.accentPressed = highlight;
        palette.accentDisabled = window;
        palette.accentText = highlightText;
        palette.accentTextPressed = highlightText;
        palette.accentTextDisabled = grayText;
        palette.focus = text;

        palette.buttonBackground = solid(system.button);
        palette.buttonBackgroundHot = highlightText;
        palette.buttonBackgroundPressed = highlightText;
        palette.buttonBackgroundDisabled = window;

        palette.buttonBorder = buttonText;
        palette.buttonBorderHot = highlight;
        palette.buttonBorderPressed = highlightText;
        palette.buttonBorderDisabled = grayText;

        palette.buttonText = buttonText;
        palette.buttonTextHot = highlight;
        palette.buttonTextPressed = highlight;
        palette.buttonTextDisabled = grayText;

        palette.checkBackground = solid(system.button);
        palette.checkBackgroundHot = highlightText;
        palette.checkBackgroundPressed = highlight;
        palette.checkBackgroundDisabled = window;

        palette.checkBorder = buttonText;
        palette.checkBorderHot = highlight;
        palette.checkBorderPressed = highlight;
        palette.checkBorderDisabled = grayText;

        palette.scrollBarBackground = solid(Color.transparent);
        palette.scrollBarBackgroundHot = window;
        palette.scrollBarThumb = buttonText;
        palette.scrollBarArrow = buttonText;

        return palette;
    }

    static Brush solid(Color color)
    {
        return new SolidColorBrush(color);
    }

    Styles  _styles;
    Palette _light, _dark;
    bool    _inUse;

    // The palette for the settings as they were when they had this number.
    Palette _palette;
    uint    _revision;

    // Of the program, and set before main.
    __gshared Theme function() s_default;

    // Of the thread, like the brushes in a theme.
    static Theme             s_current;
    static ThemeMode         s_mode;
    static SystemColors      s_system;
    static Palette[2]        s_accents;     // for light windows and for dark ones
    static Palette           s_contrast;
    static bool              s_isRead;
    static uint              s_revision = 1;
    static void delegate()[] s_followers;
}
