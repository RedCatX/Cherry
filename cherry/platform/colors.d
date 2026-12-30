module cherry.platform.colors;

import cherry.platform.render : Color;

/**
 * The colours the user has chosen for everything on the desktop, as the settings
 * of the system have them.
 *
 * What is made of them is up to a theme.  This says no more than what was chosen,
 * and starts out as a system nobody has changed anything about.
 */
struct SystemColors
{
    /// Whether applications are to be dark.
    bool isDark;

   /**
    * Whether the user has one of the contrast themes on, for want of eyes that can
    * do with less.  Everything ought to be in the seven colours from `window` on
    * then, and in no others.
    */
    bool isContrast;

   /**
    * The colour the user has picked for what is to stand out, and the shades of it
    * that can be told from a light surface and from a dark one.
    */
    Color accent = colorOf("#0078d4");
    /// ditto
    Color accentOnLight = colorOf("#0067c0");
    /// ditto
    Color accentOnDark = colorOf("#4cc2ff");

    /// What a window is filled with, and the text on it.
    Color window = Color.white;
    /// ditto
    Color windowText = Color.black;

    /// The same for a button and for what is selected.
    Color button = colorOf("#f0f0f0");
    /// ditto
    Color buttonText = Color.black;
    /// ditto
    Color highlight = colorOf("#0078d7");
    /// ditto
    Color highlightText = Color.white;

    /// The text on something that is disabled.
    Color grayText = colorOf("#6d6d6d");
}

private Color colorOf(string s) pure
{
    return Color.fromJuice(s);
}

unittest
{
    // Usable as it is, on a system that has no answer.
    immutable colors = SystemColors.init;

    assert(!colors.isDark && !colors.isContrast);
    assert(colors.accent == Color.fromJuice("#0078d4"));
    assert(colors.window == Color.white && colors.windowText == Color.black);
}
