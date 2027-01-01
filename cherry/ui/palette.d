module cherry.ui.palette;

import std.algorithm.searching : canFind;
import std.traits : getUDAs;

import cherry.core.binding : constant;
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
 * **The names are those that many controls share**, and there are no others.  What
 * only one control or one theme paints with it declares itself, see `like`, and a
 * palette keeps it under the name of that class:
 * ---
 * palette: { accent: "#0067c0", Rating.star: "#ffaa00" }
 * ...
 * background: @palette.Rating.star
 * ---
 * So a control that Cherry has never heard of has colours like all the others, and
 * nothing has to be changed here for it.
 *
 * **It can be filled in until it is used** and is frozen from then on, along with
 * its brushes, each of which already is once it has been put here.  Another look
 * means another palette.  Because of that nobody has to listen to it, and it knows
 * nothing of those it serves.
 *
 * **A frozen one is good for every thread**, so one palette can serve the windows of
 * all of them.  Freeze it before it is given to another one.  It is no Freezable
 * itself, as that is for objects with properties, but goes by the same rules.
 *
 * The names are the same for all themes.  That is what lets a palette of the
 * program outlive a change of the theme, and what makes a misspelled colour an error
 * of the build.
 */
@constant
final class Palette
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
    * The colours that a class has declared for itself, each under its name there.
    * ---
    * palette.of!Rating.star = new SolidColorBrush(Color.white);
    * ---
    */
    @property DeclaredColors!(Owner.Colors) of(Owner)() pure nothrow @nogc
    if (is(Owner.Colors == struct))
    {
        return DeclaredColors!(Owner.Colors)(this);
    }

    /// Whether it stays as it is from now on.
    @property bool isFrozen() const pure nothrow @nogc
    {
        return _isFrozen;
    }

    /// Makes it stay as it is.  Using it does the same.
    void freeze() pure nothrow @nogc
    {
        // Not written again: by then other threads may be reading it.
        if (!_isFrozen)
            _isFrozen = true;
    }

   /**
    * This palette with the colours it leaves open taken from another one, and
    * itself if there are none.
    *
    * The same for the same two, every time it is asked.
    */
    Palette over(Palette under)
    {
        freeze();

        if (under is null || under is this || isWhole)
            return this;

        under.freeze();

        // Two threads may ask at a time, and are to be told the same.
        synchronized (this)
        {
            if (auto known = under in _over)
                return *known;

            auto whole = new Palette;

            whole._brushes = filled(_brushes, under._brushes);

            // Nobody writes to these any more, so they need not be copied.
            foreach (colors, brushes; under._declared)
                whole._declared[colors] = brushes;

            foreach (colors, brushes; _declared)
            {
                auto below = colors in under._declared;
                whole._declared[colors] = below is null ? brushes : filled(brushes, *below);
            }

            whole.freeze();

            return _over[under] = whole;
        }
    }

    /// Whether it has a colour for every name of its own.  What classes have declared is
    /// no part of that, as there is always something to take in its place.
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

private:
    void put(size_t index, Brush value)
    {
        prepare(value);
        _brushes[index] = value;
    }

    void putDeclared(Colors)(size_t index, Brush value)
    {
        prepare(value);

        if (typeid(Colors) !in _declared)
            _declared[typeid(Colors)] = new Brush[Colors.tupleof.length];

        _declared[typeid(Colors)][index] = value;
    }

    Brush declared(Colors)(size_t index)
    {
        auto brushes = typeid(Colors) in _declared;
        return brushes is null ? null : (*brushes)[index];
    }

    /// Before a brush is put in.
    void prepare(Brush value)
    {
        if (_isFrozen)
            throw new Exception("A palette is frozen once it is used and cannot be changed.");

        if (value !is null)
            value.freeze();
    }

    /// Some brushes, with others where there are none.
    static Brush[] filled(Brush[] brushes, Brush[] under)
    {
        auto all = brushes.dup;

        foreach (i, ref brush; all)
            if (brush is null)
                brush = under[i];

        return all;
    }

    Brush[names.length] _brushes;
    bool                _isFrozen;

    // What classes have declared, as far as it is named here: by the struct it is
    // declared in, in the order it has there.
    Brush[][TypeInfo_Struct] _declared;

    // What it has come to over other palettes.  There are as many of those as a
    // program has themes and modes, and threads with windows.  The only thing here
    // that is written once it is frozen, and that under a lock.
    Palette[Palette]    _over;
}

/**
 * Names the colour of a palette that is taken for one a class has declared, as long as
 * nobody has given that one a brush.
 *
 * Declaring colours takes a struct named `Colors` in the class, with a field for each
 * of them.  It is there for its names, and nobody makes one:
 * ---
 * class Rating : Control
 * {
 *     static struct Colors
 *     {
 *         @like("accent")       Brush star;
 *         @like("buttonBorder") Brush empty;
 *         Brush glow;
 *     }
 * }
 * ---
 * A theme that knows the control says what they are in its palettes, `Rating.star:
 * "#ffaa00"`, and one that does not still has an accent for the stars.  The same goes
 * for the colours of a contrast theme.  Without a `like` there is no brush until
 * somebody has named it, and nothing is painted.
 *
 * A theme declares what only its own styles paint with in the same way.
 */
struct like
{
    /// One of Palette.names.
    string color;
}

/// The colours that a class has declared, as they are in one palette; see Palette.of.
struct DeclaredColors(Colors)
{
    static foreach (i, color; Colors.tupleof)
    {
        static assert(is(typeof(color) == Brush), "`" ~ __traits(identifier, color)
                      ~ "` is declared as a colour and has to be a Brush");

        mixin("/// The brush of this name, or the one there is in its place.
               @property Brush ", __traits(identifier, color), "()
               {
                   auto brush = _palette.declared!Colors(", i, ");
                   return brush is null ? ", standIn!color, " : brush;
               }

               /// ditto
               @property void ", __traits(identifier, color), "(Brush value)
               {
                   _palette.putDeclared!Colors(", i, ", value);
               }");
    }

private:
    /// What is taken for a colour without a brush, as D.
    template standIn(alias color)
    {
        alias likes = getUDAs!(color, like);

        static if (likes.length == 0)
            enum standIn = "null";
        else
        {
            static assert(likes.length == 1 && Palette.names.canFind(likes[0].color),
                          "`" ~ __traits(identifier, color) ~ "` has to be like one colour of a"
                          ~ " palette, and `" ~ likes[0].color ~ "` is none");

            enum standIn = "_palette." ~ likes[0].color;
        }
    }

    Palette _palette;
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
    assert(red.isFrozen && light.isFrozen && red.over(light).isFrozen);

    auto striped = new Palette;
    striped.window = new LinearGradientBrush(Color.black, Color.black);
    assert(!striped.isDark, "nobody can say");
}

unittest
{
    import std.exception : assertThrown;
    import cherry.core.binding : bindProperty;
    import cherry.platform.render : Color;
    import cherry.ui.media.brush : SolidColorBrush;

    // A brush stays as it is as soon as it is in there, and a palette when it is told
    // to or used.
    auto palette = new Palette;
    auto brush = new SolidColorBrush(Color.white);
    palette.window = brush;
    assert(brush.isFrozen && !palette.isFrozen);

    palette.window = null;
    palette.accent = brush;
    palette.text = brush;
    palette.freeze();
    assert(palette.isFrozen);
    assertThrown(palette.window = brush);

    // One that follows something would stop doing so without a word, and is refused.
    auto source = new SolidColorBrush(Color.black), bound = new SolidColorBrush;
    bindProperty(bound, SolidColorBrush.colorProperty, source, SolidColorBrush.colorProperty);

    auto other = new Palette;
    assertThrown(other.accent = bound);
    assert(other.accent is null && !bound.isFrozen);

    // What was not taken by a frozen one is not frozen, either.
    auto late = new SolidColorBrush;
    assertThrown(palette.window = late);
    assert(!late.isFrozen);
}

unittest
{
    import std.exception : assertThrown;
    import cherry.platform.render : Color;
    import cherry.ui.media.brush : SolidColorBrush;

    // What a class has declared, without a word about it in here.
    static class Rating
    {
        static struct Colors
        {
            @like("accent") Brush star;
            @like("text")   Brush empty;
            Brush glow;
        }
    }

    static class Stars : Rating { }
    static class Dial { static struct Colors { Brush glow; } }

    auto white = new SolidColorBrush(Color.white), black = new SolidColorBrush(Color.black);
    auto red = new SolidColorBrush(Color.rgb(1, 0, 0));

    // As long as there is no brush for it, the one it is like is taken.
    auto theme = new Palette;
    assert(theme.of!Rating.star is null);
    theme.accent = black;
    assert(theme.of!Rating.star is black && theme.of!Rating.glow is null);

    // The same name in another class is another colour, and a derived class has those of
    // its base.
    theme.of!Rating.glow = white;
    assert(white.isFrozen && theme.of!Rating.glow is white);
    assert(theme.of!Dial.glow is null && theme.of!Stars.glow is white);

    // Over another palette one by one, like all the others.
    auto own = new Palette;
    own.of!Rating.star = red;
    own.of!Dial.glow = red;

    auto both = own.over(theme);
    assert(both.of!Rating.star is red && both.of!Rating.glow is white && both.of!Dial.glow is red);
    assert(both.accent is black && both.of!Rating.empty is null);

    // And neither of the two has got anything from the other.
    assert(own.of!Rating.glow is null && own.of!Rating.empty is null);
    assert(theme.of!Rating.star is black && theme.of!Dial.glow is null);

    // What it is like may come from the upper one as well, but a name goes first.
    auto blue = new Palette;
    blue.accent = white;
    assert(blue.over(theme).of!Rating.star is white && blue.over(both).of!Rating.star is red);

    // Frozen is frozen.
    assertThrown(both.of!Rating.star = white);
    assertThrown(theme.of!Dial.glow = white);

    // What the build refuses.
    static class Wrong(T, string name)
    {
        static struct Colors { @like(name) T tint; }
    }

    static assert( __traits(compiles, { theme.of!(Wrong!(Brush, "accent")).tint = white; }));
    static assert(!__traits(compiles, { theme.of!(Wrong!(Brush, "acent")).tint = white; }));
    static assert(!__traits(compiles, { theme.of!(Wrong!(Brush, "isDark")).tint = white; }));
    static assert(!__traits(compiles, { theme.of!(Wrong!(Color, "accent")).tint = Color.white; }));
    static assert(!__traits(compiles, theme.of!Rating.stra));
    static assert(!__traits(compiles, theme.of!Object));
}

unittest
{
    import core.thread : Thread;
    import cherry.platform.render : Color;
    import cherry.ui.media.brush : SolidColorBrush;

    // One palette for the windows of all threads: they see the same colours, and what
    // it comes to over another one is one and the same object for them, whoever asks
    // first.
    auto light = new Palette;
    light.window = new SolidColorBrush(Color.white);
    light.freeze();

    Palette[] own;
    foreach (i; 0 .. 200)
    {
        own ~= new Palette;
        own[$ - 1].accent = new SolidColorBrush(Color.black);
        own[$ - 1].freeze();
    }

    Palette[][4] seen;
    bool[4] isRight;

    static Thread asking(Palette[] own, Palette light, ref Palette[] seen, ref bool isRight)
    {
        auto answers = &seen;
        auto right = &isRight;

        return new Thread({
            foreach (palette; own)
                *answers ~= palette.over(light);

            auto last = (*answers)[$ - 1];
            *right = !last.isDark && (cast(SolidColorBrush) last.accent).color == Color.black;
        });
    }

    Thread[] threads;
    foreach (i; 0 .. seen.length)
        threads ~= asking(own, light, seen[i], isRight[i]);
    foreach (thread; threads)
        thread.start();
    foreach (thread; threads)
        thread.join();

    foreach (i; 0 .. seen.length)
        assert(isRight[i] && seen[i] == seen[0]);
}
