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
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{FluentTheme {
            light: Palette {
                window: "#fafafa",
                text: "#e4000000",
                accentDisabled: "#37000000",
                accentTextPressed: "#b3ffffff",
                accentTextDisabled: "#ffffff",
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
                buttonTextDisabled: "#5c000000",

                checkBackground: "#06000000",
                checkBackgroundHot: "#0f000000",
                checkBackgroundPressed: "#18000000",
                checkBackgroundDisabled: "#00ffffff",
                checkBorder: "#72000000",
                checkBorderHot: "#72000000",
                checkBorderPressed: "#37000000",
                checkBorderDisabled: "#37000000",

                scrollBarBackground: "#00ffffff",
                scrollBarBackgroundHot: "#f9f9f9",
                scrollBarThumb: "#72000000",
                scrollBarArrow: "#72000000"
            },

            dark: Palette {
                window: "#202020",
                text: "#ffffff",
                accentDisabled: "#28ffffff",
                accentTextPressed: "#80000000",
                accentTextDisabled: "#87ffffff",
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
                buttonTextDisabled: "#5dffffff",

                checkBackground: "#19000000",
                checkBackgroundHot: "#0bffffff",
                checkBackgroundPressed: "#12ffffff",
                checkBackgroundDisabled: "#00ffffff",
                checkBorder: "#8bffffff",
                checkBorderHot: "#8bffffff",
                checkBorderPressed: "#28ffffff",
                checkBorderDisabled: "#28ffffff",

                scrollBarBackground: "#00ffffff",
                scrollBarBackgroundHot: "#2c2c2c",
                scrollBarThumb: "#8bffffff",
                scrollBarArrow: "#8bffffff"
            },

            Style {
                target: Window,
                background: @palette.window,
                foreground: @palette.text
            }

            Style => buttons {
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

            // A button like the others, that stands out while it is on.
            Style {
                target: ToggleButton,
                basedOn: buttons,

                State {
                    when: @checked,
                    background: @palette.accent,
                    borderBrush: @palette.accent,
                    foreground: @palette.accentText
                }
                State {
                    when: @{ checked && isMouseOver },
                    background: @palette.accentHot,
                    borderBrush: @palette.accentHot
                }
                State {
                    when: @{ checked && isPressed },
                    background: @palette.accentPressed,
                    borderBrush: @palette.accentPressed,
                    foreground: @palette.accentTextPressed
                }
                State {
                    when: @{ checked && !isEnabled },
                    background: @palette.accentDisabled,
                    borderBrush: @palette.checkBorderDisabled,
                    foreground: @palette.accentTextDisabled
                }
            }

            // What a check box and a radio button have in common.  The background and the border
            // are those of the box, which stays in line with the first row of the text.
            boxes: Style {
                target: ToggleButton,

                background: @palette.checkBackground,
                borderBrush: @palette.checkBorder,
                foreground: @palette.text,
                borderThickness: 1,
                padding: "8,8,4,8",
                minHeight: 32,

                // Without a text it is no wider than the box.
                State { when: @{ content.empty }, padding: 0 }

                State {
                    when: @isMouseOver,
                    background: @palette.checkBackgroundHot,
                    borderBrush: @palette.checkBorderHot
                }
                State {
                    when: @isPressed,
                    background: @palette.checkBackgroundPressed,
                    borderBrush: @palette.checkBorderPressed
                }
                State {
                    when: @{ !isEnabled },
                    background: @palette.checkBackgroundDisabled,
                    borderBrush: @palette.checkBorderDisabled,
                    foreground: @palette.buttonTextDisabled
                }
                State {
                    when: @checked,
                    background: @palette.accent,
                    borderBrush: @palette.accent
                }
                State {
                    when: @{ checked && isMouseOver },
                    background: @palette.accentHot,
                    borderBrush: @palette.accentHot
                }
                State {
                    when: @{ checked && isPressed },
                    background: @palette.accentPressed,
                    borderBrush: @palette.accentPressed
                }
                State {
                    when: @{ checked && !isEnabled },
                    background: @palette.accentDisabled,
                    borderBrush: @palette.checkBorderDisabled
                }
            },

            Style {
                target: CheckBox,
                basedOn: boxes,
                cornerRadius: 4.5,

                template: Template {
                    Grid {
                        Border => box {
                            width: 20,
                            height: 20,
                            margin: "0,6",
                            horizontalAlignment: "left",
                            verticalAlignment: "top",
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius,

                            Grid {
                                Polygon => mark {
                                    points: ["1.2,5.6", "2.3,4.5", "5,7.2", "11.2,1", "12.3,2.1", "5,9.4"],
                                    fill: @palette.accentText,
                                    horizontalAlignment: "center",
                                    verticalAlignment: "center",
                                    visible: false
                                }
                                Border => dash {
                                    width: 10,
                                    height: 2,
                                    cornerRadius: 1,
                                    background: @palette.accentText,
                                    visible: false
                                }
                            }
                        }

                        Border {
                            margin: "20,0,0,0",

                            ContentPresenter {
                                margin: @padding,
                                horizontalAlignment: @horizontalContentAlignment,
                                verticalAlignment: @verticalContentAlignment
                            }
                        }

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
                    State { when: @checked, mark.visible: true }
                    State { when: @mixed, mark.visible: false, dash.visible: true }
                    State {
                        when: @isPressed,
                        mark.fill: @palette.accentTextPressed,
                        dash.background: @palette.accentTextPressed
                    }
                    State {
                        when: @{ !isEnabled },
                        mark.fill: @palette.accentTextDisabled,
                        dash.background: @palette.accentTextDisabled
                    }
                }

                // On, too, as far as it can be seen.
                State {
                    when: @mixed,
                    background: @palette.accent,
                    borderBrush: @palette.accent
                }
                State {
                    when: @{ mixed && isMouseOver },
                    background: @palette.accentHot,
                    borderBrush: @palette.accentHot
                }
                State {
                    when: @{ mixed && isPressed },
                    background: @palette.accentPressed,
                    borderBrush: @palette.accentPressed
                }
                State {
                    when: @{ mixed && !isEnabled },
                    background: @palette.accentDisabled,
                    borderBrush: @palette.checkBorderDisabled
                }
            }

            // A dot in a circle, which grows under the mouse and gives way when pressed.
            Style {
                target: RadioButton,
                basedOn: boxes,
                cornerRadius: 10,

                template: Template {
                    Grid {
                        Border => circle {
                            width: 20,
                            height: 20,
                            margin: "0,6",
                            horizontalAlignment: "left",
                            verticalAlignment: "top",
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius,

                            Grid {
                                Border => dot {
                                    width: 12,
                                    height: 12,
                                    cornerRadius: 6,
                                    background: @palette.accentText,
                                    visible: false
                                }
                            }
                        }

                        Border {
                            margin: "20,0,0,0",

                            ContentPresenter {
                                margin: @padding,
                                horizontalAlignment: @horizontalContentAlignment,
                                verticalAlignment: @verticalContentAlignment
                            }
                        }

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

                    // It is there as soon as the button is down.
                    State { when: @{ checked || isPressed }, dot.visible: true }
                    State { when: @isMouseOver, dot.width: 14, dot.height: 14, dot.cornerRadius: 7 }
                    State { when: @isPressed, dot.width: 10, dot.height: 10, dot.cornerRadius: 5 }
                    State { when: @{ !isEnabled }, dot.background: @palette.accentTextDisabled }
                }
            }

            // A line at rest, and a scroll bar with everything that belongs to it once the
            // mouse is there.  It takes the same room all the while: nothing moves, nobody
            // has to aim at a line, and the arrows work where they are not seen yet.
            Style {
                target: ScrollBar,

                background: @palette.scrollBarBackground,
                cornerRadius: 6,

                template: Template {
                    Grid {
                        minWidth: 12,
                        minHeight: 12,

                        Border {
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius
                        }

                        RepeatButton => back {
                            minHeight: 14,
                            verticalAlignment: "top",
                            focusable: false,

                            template: Template {
                                ContentPresenter {
                                    horizontalAlignment: "center",
                                    verticalAlignment: "center"
                                }
                            },

                            Polygon => backArrow { points: ["0,5", "3,0", "5,0", "8,5", "8,6", "0,6"] }
                        }

                        RepeatButton => forward {
                            minHeight: 14,
                            verticalAlignment: "bottom",
                            focusable: false,

                            template: Template {
                                ContentPresenter {
                                    horizontalAlignment: "center",
                                    verticalAlignment: "center"
                                }
                            },

                            Polygon => forwardArrow { points: ["0,0", "8,0", "8,1", "5,6", "3,6", "0,1"] }
                        }

                        Track => track {
                            margin: "0,14",
                            orientation: @orientation,
                            minimum: @minimum,
                            maximum: @maximum,
                            value: @value,
                            viewport: @viewport,

                            before: RepeatButton => pageBack {
                                focusable: false,
                                template: Template { Element { } }
                            },

                            thumb: Thumb => thumb {
                                minHeight: 30,
                                padding: "4,0",

                                template: Template {
                                    Border {
                                        padding: @padding,
                                        Border { background: @palette.scrollBarThumb, cornerRadius: 4 }
                                    }
                                }
                            },

                            after: RepeatButton => pageForward {
                                focusable: false,
                                template: Template { Element { } }
                            }
                        }
                    }

                    State {
                        when: @{ orientation == Orientation.horizontal },

                        backArrow.points: ["5,0", "6,0", "6,8", "5,8", "0,5", "0,3"],
                        back.minHeight: 0,
                        back.minWidth: 14,
                        back.horizontalAlignment: "left",
                        back.verticalAlignment: "stretch",

                        forwardArrow.points: ["1,0", "6,3", "6,5", "1,8", "0,8", "0,0"],
                        forward.minHeight: 0,
                        forward.minWidth: 14,
                        forward.horizontalAlignment: "right",
                        forward.verticalAlignment: "stretch",

                        track.margin: "14,0",
                        thumb.minHeight: 0,
                        thumb.minWidth: 30,
                        thumb.padding: "0,4"
                    }
                    State {
                        when: @{ isMouseOver || isDragging },
                        backArrow.fill: @palette.scrollBarArrow,
                        forwardArrow.fill: @palette.scrollBarArrow,
                        thumb.padding: "2,0"
                    }
                    State {
                        when: @{ (isMouseOver || isDragging) && orientation == Orientation.horizontal },
                        thumb.padding: "0,2"
                    }

                    // There is nothing to scroll.
                    State { when: @{ !(maximum > minimum) }, thumb.visible: false }
                }

                State {
                    when: @{ isMouseOver || isDragging },
                    background: @palette.scrollBarBackgroundHot
                }
            }

            // The scroll bars lie over the content, which so has all the room there is and
            // stays as it is when they come and go.
            Style {
                target: ScrollViewer,

                template: Template {
                    Grid {
                        Border {
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius,

                            Grid {
                                ScrollPresenter { margin: @padding }

                                ScrollBar => down {
                                    horizontalAlignment: "right",
                                    visible: @isVerticalBarShown,
                                    maximum: @{ extent.height - viewport.height },
                                    viewport: @{ viewport.height },
                                    value: @{ offset.y }
                                }
                                ScrollBar => across {
                                    orientation: "horizontal",
                                    verticalAlignment: "bottom",
                                    visible: @isHorizontalBarShown,
                                    maximum: @{ extent.width - viewport.width },
                                    viewport: @{ viewport.width },
                                    value: @{ offset.x }
                                }
                            }
                        }

                        // Inside, unlike the one of a button: it often fills the window.
                        Border => ring {
                            borderBrush: @palette.focus,
                            borderThickness: 2,
                            cornerRadius: 4,
                            isHitTestVisible: false,
                            visible: false
                        }
                    }

                    State { when: @isFocusVisible, ring.visible: true }

                    // Neither goes into the corner if both are there.
                    State { when: @isHorizontalBarShown, down.margin: "0,0,0,12" }
                    State { when: @isVerticalBarShown, across.margin: "0,0,12,0" }
                }
            }
        }}, __FILE__, line));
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
