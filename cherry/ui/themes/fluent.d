module cherry.ui.themes.fluent;

/*
 * The colours, the lengths and the radii are the ones of the Fluent theme of WPF,
 * https://github.com/dotnet/wpf, src/Microsoft.DotNet.Wpf/src/Themes, which has this
 * licence:
 *
 * The MIT License (MIT)
 *
 * Copyright (c) .NET Foundation and Contributors
 *
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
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
import cherry.ui.controls.stackpanel : Orientation;
import cherry.ui.controls.thumb : Thumb;
import cherry.ui.controls.togglebutton : ToggleButton;
import cherry.ui.controls.track : Track;
import cherry.ui.element : Element;
import cherry.ui.media.brush : LinearGradientBrush;
import cherry.ui.palette : Palette;
import cherry.ui.style : Style;
import cherry.ui.templates : Template;
import cherry.ui.theme : Theme;
import cherry.ui.window : Window;

/**
 * The look of Windows 11, light and dark, and the theme a program has unless it
 * chooses another.
 *
 * What the states change they change in the style, not in the parts of the template.
 * So a background that the program gives a button is there under the mouse as well,
 * where otherwise the one of the theme would shine through.
 *
 * The corners are half a unit rounder than in WPF, which measures them along the
 * middle of the border.  Those of the ring are rounder still, so that it keeps the
 * same distance all the way round.
 */
class FluentTheme : Theme
{
    this()
    {
        mixin(LoadComponents!"cherry/ui/themes/fluent.juice");
    }

    // What others are based on.
    private Style buttons, boxes;

    // Tests are about one thing at a time, and most of them count what a control
    // draws by itself.  Those that want a theme say which.
    version (unittest) {} else
    shared static this()
    {
        Theme.useByDefault(() => new FluentTheme);
    }
}
