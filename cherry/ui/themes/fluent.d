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

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.buttonbase : ButtonBase;
import cherry.ui.controls.contentpresenter : ContentPresenter;
import cherry.ui.controls.grid : Grid;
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
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{FluentTheme {
            light: Palette {
                window: "#fafafa",
                text: "#e4000000",
                focus: "#be000000",

                buttonBackground: "#b3ffffff",
                buttonBackgroundHot: "#80f9f9f9",
                buttonBackgroundPressed: "#4df9f9f9",
                buttonBackgroundDisabled: "#4df9f9f9",

                // Darker along the bottom edge, as if it cast a shadow.
                buttonBorder: LinearGradientBrush {
                    start: "0,1", end: "0,0", length: 3,
                    stops: ["#29000000 0.33", "#0f000000 1"]
                },
                buttonBorderHot: LinearGradientBrush {
                    start: "0,1", end: "0,0", length: 3,
                    stops: ["#29000000 0.33", "#0f000000 1"]
                },
                buttonBorderPressed: "#0f000000",
                buttonBorderDisabled: "#0f000000",

                buttonText: "#e4000000",
                buttonTextHot: "#e4000000",
                buttonTextPressed: "#9e000000",
                buttonTextDisabled: "#5c000000"
            },

            dark: Palette {
                window: "#202020",
                text: "#ffffff",
                focus: "#87ffffff",

                buttonBackground: "#0fffffff",
                buttonBackgroundHot: "#15ffffff",
                buttonBackgroundPressed: "#08ffffff",
                buttonBackgroundDisabled: "#0bffffff",

                // Lighter along the top edge, where the light falls.
                buttonBorder: LinearGradientBrush {
                    start: "0,0", end: "0,1", length: 3,
                    stops: ["#18ffffff 0.33", "#12ffffff 1"]
                },
                buttonBorderHot: LinearGradientBrush {
                    start: "0,0", end: "0,1", length: 3,
                    stops: ["#18ffffff 0.33", "#12ffffff 1"]
                },
                buttonBorderPressed: "#12ffffff",
                buttonBorderDisabled: "#12ffffff",

                buttonText: "#ffffff",
                buttonTextHot: "#ffffff",
                buttonTextPressed: "#c5ffffff",
                buttonTextDisabled: "#5dffffff"
            },

            Style {
                target: Window,
                background: @palette.window,
                foreground: @palette.text
            }

            Style {
                target: ButtonBase,

                background: @palette.buttonBackground,
                borderBrush: @palette.buttonBorder,
                foreground: @palette.buttonText,
                borderThickness: 1,
                cornerRadius: 4.5,
                padding: "11,5,11,6",
                horizontalContentAlignment: "center",
                verticalContentAlignment: "center",

                template: Template {
                    Grid {
                        Border {
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius,

                            ContentPresenter {
                                margin: @padding,
                                horizontalAlignment: @horizontalContentAlignment,
                                verticalAlignment: @verticalContentAlignment
                            }
                        }

                        // Around the button and not a part of it: the mouse is not over
                        // the button there, and nothing moves when it comes.
                        Border => ring {
                            margin: -3,
                            borderBrush: @palette.focus,
                            borderThickness: 2,
                            cornerRadius: 7.5,
                            isHitTestVisible: false,
                            visible: false
                        }
                    }

                    State { when: @isFocusVisible, ring.visible: true }
                }

                // From the weakest to the strongest: a button that is pressed has the
                // mouse over it as well.
                State {
                    when: @isMouseOver,
                    background: @palette.buttonBackgroundHot,
                    borderBrush: @palette.buttonBorderHot,
                    foreground: @palette.buttonTextHot
                }
                State {
                    when: @isPressed,
                    background: @palette.buttonBackgroundPressed,
                    borderBrush: @palette.buttonBorderPressed,
                    foreground: @palette.buttonTextPressed
                }
                State {
                    when: @{ !isEnabled },
                    background: @palette.buttonBackgroundDisabled,
                    borderBrush: @palette.buttonBorderDisabled,
                    foreground: @palette.buttonTextDisabled
                }
            }
        }}, __FILE__, line));
    }

    // Tests are about one thing at a time, and most of them count what a control
    // draws by itself.  Those that want a theme say which.
    version (unittest) {} else
    shared static this()
    {
        Theme.useByDefault(() => new FluentTheme);
    }
}
