module cherry.ui.themes.aero;

/*
 * The colours, the lengths and the radii are the ones of the Aero theme of WPF,
 * https://github.com/dotnet/wpf, src/Microsoft.DotNet.Wpf/src/Themes, which has the
 * licence that is in fluent.d.
 */

import cherry.core.juice.compiler : LoadComponents;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.buttonbase : ButtonBase;
import cherry.ui.controls.checkbox : CheckBox;
import cherry.ui.controls.contentpresenter : ContentPresenter;
import cherry.ui.controls.grid : Grid;
import cherry.ui.controls.polygon : Polygon;
import cherry.ui.controls.radiobutton : RadioButton;
import cherry.ui.controls.repeatbutton : RepeatButton;
import cherry.ui.controls.scrollbar : ScrollBar;
import cherry.ui.controls.scrollpresenter : ScrollPresenter;
import cherry.ui.controls.scrollviewer : ScrollViewer;
import cherry.ui.controls.stackpanel : Orientation, StackPanel;
import cherry.ui.controls.thumb : Thumb;
import cherry.ui.controls.togglebutton : ToggleButton;
import cherry.ui.controls.track : Track;
import cherry.ui.element : Element;
import cherry.ui.media.brush : Brush, LinearGradientBrush, RadialGradientBrush;
import cherry.ui.palette : like, Palette;
import cherry.ui.style : Style;
import cherry.ui.templates : Template;
import cherry.ui.theme : Theme;
import cherry.ui.window : Window;

/**
 * The look of Windows 7, on any Windows.
 * ---
 * Theme.current = new AeroTheme;
 * ---
 *
 * It was never dark, and so has one palette for both modes.  Its blue is its own as
 * well, and not the accent that the user has picked for a later Windows.  A contrast
 * theme is followed like in every other.
 *
 * What the states change they change in the style wherever they can, as in FluentTheme:
 * a background that the program gives a button is there in all of them.
 *
 * The corners are half a unit rounder than in WPF, which measures them along the
 * middle of the border.  A radio button is as large as a check box, where WPF has it
 * smaller by one, so that their texts are in line.
 *
 * Scroll bars are beside the content and take room from it, unlike those of FluentTheme.
 */
class AeroTheme : Theme
{
    /// What is drawn here and in no other theme.  A contrast theme has nothing like light
    /// and shadow, and goes without.
    static struct Colors
    {
        /// The line along the inside of the border of a button, like light on glass,
        /// and the same one while the button has the keyboard.
        Brush innerBorder;
        Brush innerBorderFocused;   /// ditto

        /// What the border casts on a button that is down.
        Brush topShadow;
        Brush leftShadow;           /// ditto

        /// The sunken middle of a check box or a radio button, and the line around it.
        Brush inside, insideHot, insidePressed;
        /// ditto
        Brush insideBorder, insideBorderHot, insideBorderPressed, insideBorderDisabled;

        /// The mark of a check box, and the light around it.
        @like("controlText")         Brush mark;
        @like("controlTextHot")      Brush markHot;             /// ditto
        @like("accentTextPressed")   Brush markPressed;         /// ditto
        @like("controlTextDisabled") Brush markDisabled;        /// ditto
        Brush halo;                                             /// ditto

        /// What fills the middle of a check box that is mixed, the line around that, and
        /// the light on it.
        @like("controlText")         Brush mixed;
        @like("controlTextHot")      Brush mixedHot;            /// ditto
        @like("accentTextPressed")   Brush mixedPressed;        /// ditto
        @like("controlTextDisabled") Brush mixedDisabled;       /// ditto
        Brush mixedBorder, mixedBorderPressed, mixedBorderDisabled;     /// ditto
        Brush shine, shineHot, shinePressed;                    /// ditto

        /// The dot of a radio button, and the line around it.
        @like("controlText")         Brush dot;
        @like("controlTextHot")      Brush dotHot;              /// ditto
        @like("accentTextPressed")   Brush dotPressed;          /// ditto
        @like("controlTextDisabled") Brush dotDisabled;         /// ditto
        Brush dotBorder, dotBorderDisabled;                     /// ditto

        /// What darkens the edges of a scroll bar, over its background.  Here and below
        /// there is one for those that go down and one for those that lie.
        Brush trackShade, trackShadeAcross;
        /// What is behind a scroll bar with nothing to scroll, and where two of them meet.
        Brush trackDisabled, corner;

        /// The thumb of a scroll bar, and its arrows while the mouse is there.
        @like("control")              Brush thumb, thumbAcross;
        @like("controlHot")           Brush thumbHot, thumbHotAcross;           /// ditto
        @like("controlPressed")       Brush thumbPressed, thumbPressedAcross;   /// ditto
        @like("controlBorder")        Brush thumbBorder;                        /// ditto
        @like("controlBorderHot")     Brush thumbBorderHot;                     /// ditto
        @like("controlBorderPressed") Brush thumbBorderPressed;                 /// ditto
        Brush thumbLight, thumbShadow;                                          /// ditto

        /// The three lines on the thumb.
        @like("controlText")          Brush grip, gripAcross;
        @like("controlTextHot")       Brush gripHot, gripHotAcross;             /// ditto
        @like("controlTextPressed")   Brush gripPressed, gripPressedAcross;     /// ditto

        /// The arrows while the mouse is there.  Before that they are ScrollBar.arrow.
        @like("controlText")          Brush arrow;
        @like("controlTextHot")       Brush arrowHot;                           /// ditto
        @like("controlTextPressed")   Brush arrowPressed;                       /// ditto
    }

    this()
    {
        mixin(LoadComponents!"cherry/ui/themes/aero.juice");
    }

    // What others are based on.
    private Style buttons, boxes, arrows, arrowsAcross, thumbs, thumbsAcross;
}
