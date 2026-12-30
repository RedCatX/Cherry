module cherry.ui.palette;

import cherry.core.binding : constant;
import cherry.core.threading : DispatcherObject;
import cherry.platform.render : SolidPaint;
import cherry.ui.media.brush : Brush;

/**
 * The colours a theme paints with, by name.
 *
 * A theme says which of them goes where, `background: @palette.buttonBackground`,
 * and not what it is.  So a dark window has the same buttons as a light one and
 * another palette, and a style of the program can use the colours of the theme:
 * ---
 * Style {
 *     target: Border,
 *     background: @palette.accent
 * }
 * ---
 *
 * **Every element has one**, see Element.palette: the one it was given or the one
 * from above, which for a window is that of its theme.
 *
 * **Colours can be left open.** Those that a palette does not name are the ones
 * there would be without it.  One button that turns red under the mouse takes one
 * colour, and has all the others from the window, also when that turns dark:
 * ---
 * Button {
 *     content: "Delete",
 *     palette: { buttonBackgroundHot: "#c42b1c", buttonTextHot: "#ffffff" }
 * }
 * ---
 *
 * **It can be filled in until it is used** and stays as it is from then on, like a
 * style.  Another look means another palette.  Because of that nobody has to listen
 * to it, and it knows nothing of those it serves.
 *
 * The names are the same for all themes.  That is what lets a palette of the
 * program outlive a change of the theme, and what makes a misspelled colour an error
 * of the build.
 */
@constant
final class Palette : DispatcherObject
{
    /// All the names there are.
    static immutable string[] names = [
        // A window, and the text in it.
        "window", "text",

        // What is to stand out, in the colour the user has picked, and the text on
        // that.
        "accent",     "accentHot", "accentPressed",     "accentDisabled",
        "accentText",              "accentTextPressed", "accentTextDisabled",

        // The ring round whatever has the keyboard.
        "focus",

        // A button, and what it is like under the mouse, pressed and disabled.
        "buttonBackground", "buttonBackgroundHot", "buttonBackgroundPressed", "buttonBackgroundDisabled",
        "buttonBorder",     "buttonBorderHot",     "buttonBorderPressed",     "buttonBorderDisabled",
        "buttonText",       "buttonTextHot",       "buttonTextPressed",       "buttonTextDisabled",

        // The box of a check box and the circle of a radio button while they are off.  On,
        // they have the colours of what stands out.
        "checkBackground", "checkBackgroundHot", "checkBackgroundPressed", "checkBackgroundDisabled",
        "checkBorder",     "checkBorderHot",     "checkBorderPressed",     "checkBorderDisabled",

        // A scroll bar, and what it is like under the mouse, the thumb in it and the
        // arrows at its ends.
        "scrollBarBackground", "scrollBarBackgroundHot", "scrollBarThumb", "scrollBarArrow"
    ];

    static foreach (i, name; names)
    {
        mixin("/// The brush of this name, or null where it has been left open.
               @property Brush ", name, "() pure nothrow @nogc { return _brushes[", i, "]; }

               /// ditto
               @property void ", name, "(Brush value) { put(", i, ", value); }");
    }

   /**
    * This palette with the colours it leaves open taken from another one, and
    * itself if there are none.
    *
    * The same for the same two, every time it is asked.
    */
    Palette over(Palette under)
    {
        use();

        if (under is null || under is this || isWhole)
            return this;

        if (auto known = under in _over)
            return *known;

        auto whole = new Palette;

        foreach (i, brush; _brushes)
            whole._brushes[i] = brush is null ? under._brushes[i] : brush;

        under.use();
        whole.use();

        return _over[under] = whole;
    }

    /// Whether it has a colour for everything.
    @property bool isWhole() const pure nothrow @nogc
    {
        foreach (brush; _brushes)
            if (brush is null)
                return false;

        return true;
    }

   /**
    * Whether it is one for dark windows, going by how light the window is.  With a
    * window of more than one colour, or none, it is not.
    */
    @property bool isDark()
    {
        auto solid = cast(SolidPaint) window;
        if (solid is null)
            return false;

        immutable color = solid.color;
        return 0.299f * color.r + 0.587f * color.g + 0.114f * color.b < 0.5f;
    }

package(cherry.ui):
    /// From now on it stays as it is.
    void use() pure nothrow @nogc
    {
        _inUse = true;
    }

private:
    void put(size_t index, Brush value)
    {
        verifyAccess();

        if (_inUse)
            throw new Exception("A palette cannot be changed once it is used.");

        _brushes[index] = value;
    }

    Brush[names.length] _brushes;
    bool                _inUse;

    // What it has come to over other palettes.  There are as many of those as a
    // program has themes and modes.
    Palette[Palette]    _over;
}

unittest
{
    import std.exception : assertThrown;
    import cherry.platform.render : Color;
    import cherry.ui.media.brush : LinearGradientBrush, SolidColorBrush;

    static Palette filled(string color)
    {
        auto palette = new Palette;
        static foreach (name; Palette.names)
            __traits(getMember, palette, name) = Brush.fromJuice(color);
        return palette;
    }

    auto light = filled("#ffffff"), dark = filled("#202020");
    assert(light.isWhole && dark.isWhole);
    assert(!light.isDark && dark.isDark);

    // One colour of its own, and the others from whatever lies under it.
    auto red = new Palette;
    auto brush = new SolidColorBrush(Color.rgb(1, 0, 0));
    red.buttonBackgroundHot = brush;

    assert(!red.isWhole && red.window is null && !red.isDark);
    assert(red.over(light).buttonBackgroundHot is brush);
    assert(red.over(light).window is light.window && red.over(dark).window is dark.window);
    assert(red.over(dark).isWhole && red.over(dark).isDark);

    // The same object for the same question, or everybody who reads it twice would
    // take it for a change.
    assert(red.over(light) is red.over(light) && red.over(light) !is red.over(dark));

    // There is nothing to add to a whole one, and nothing to add from none.
    assert(light.over(dark) is light && red.over(null) is red);

    // Asking is using.
    assertThrown(red.text = brush);
    assertThrown(light.text = brush);
    assertThrown(red.over(light).text = brush);

    auto striped = new Palette;
    striped.window = new LinearGradientBrush(Color.black, Color.black);
    assert(!striped.isDark, "nobody can say");
}
