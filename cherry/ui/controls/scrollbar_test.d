module cherry.ui.controls.scrollbar_test;

/*
 * A scroll bar with a template, in a window, worked with the mouse.
 */

version (unittest):

import core.time : msecs;

import cherry.core.binding : BindingMode, bindProperty;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : pump, withDispatcher;
import cherry.core.value : Value;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render : Rect, Thickness;
import cherry.platform.window : MouseButton, PlatformWindowHost;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input;
import cherry.ui.templates : Template;
import cherry.ui.testing : makeWindow, TestWindow;

private:

/// The looks to try it with.
class Looks
{
    Template down, across, bare;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Looks {
            // Arrows of 20 at the ends, and 200 between them.
            down: Template {
                target: ScrollBar,

                Grid {
                    RepeatButton => back {
                        height: 20, verticalAlignment: "top", focusable: false
                    }
                    Track => track {
                        margin: "0,20",
                        minimum: @minimum,
                        maximum: @maximum,
                        value: @value,
                        viewport: @viewport,

                        before: RepeatButton => pageBack { focusable: false, delay: 20, interval: 2 },
                        thumb: Thumb { minHeight: 10 },
                        after: RepeatButton => pageForward { focusable: false, delay: 20, interval: 2 }
                    }
                    RepeatButton => forward {
                        height: 20, verticalAlignment: "bottom", focusable: false
                    }
                }
            },

            across: Template {
                target: ScrollBar,

                Track => track {
                    orientation: @orientation,
                    maximum: @maximum,
                    value: @value,
                    viewport: @viewport,
                    thumb: Thumb { }
                }
            },

            // Nothing in it that has a name, but things that click and are dragged.
            bare: Template {
                target: ScrollBar,

                StackPanel {
                    Button { height: 20 }
                    Thumb { height: 20 }
                }
            }
        }}, "looks.juice", line));
    }
}

/// A window with a scroll bar at its left edge, over the whole height of 240.
struct Bench
{
    TestWindow window;
    TestContainer host;
    ScrollBar bar;

    this(Template look)
    {
        window = makeWindow();
        host = new TestContainer;
        bar = new ScrollBar;

        bar.template_ = look;
        bar.width = 20;
        bar.height = 240;
        bar.maximum = 600;
        bar.viewport = 200;
        bar.horizontalAlignment = HorizontalAlignment.left;
        bar.verticalAlignment = VerticalAlignment.top;
        host.children.add(bar);
        window.window.content = host;
        window.window.updateLayout();
    }

    @property PlatformWindowHost input() { return window.platform.host; }

    /// A press at this height and the release there.
    void click(int y)
    {
        input.onMouseMove(10, y);
        input.onMouseDown(MouseButton.left, 10, y);
        input.onMouseUp(MouseButton.left, 10, y);
        window.window.updateLayout();
    }

    Rect thumb()
    {
        window.window.updateLayout();
        return bar.part!Track("track").thumb.arrangedRect;
    }
}

unittest
{
    // On its own it goes where it is told to.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench((new Looks).down);

        float[] asked;
        b.bar.onScroll ~= (Element sender, RoutedEventArgs args) {
            assert(args.source is b.bar);
            asked ~= (cast(ScrollEventArgs) args).value;
        };

        // 200 of 800 are seen, and so the thumb takes 50 of the 200 there are.
        assert(b.thumb == Rect(0, 0, 20, 50));

        // The arrows.
        b.click(230);
        b.click(230);
        assert(b.bar.value == 32 && asked == [16, 32]);
        b.click(10);
        assert(b.bar.value == 16);
        b.click(10);
        b.click(10);
        assert(b.bar.value == 0 && asked == [16, 32, 16, 0], "there it has nothing to ask for");

        // The pages.
        asked = null;
        b.click(200);
        assert(b.bar.value == 200 && b.thumb == Rect(0, 50, 20, 50));
        b.click(200);
        b.click(210);
        assert(b.bar.value == 600 && b.thumb == Rect(0, 150, 20, 50));
        b.click(30);
        assert(b.bar.value == 400 && asked == [200, 400, 600, 400]);

        // As far as there is.
        b.bar.step = 250;
        b.click(230);
        assert(b.bar.value == 600);
        b.bar.viewport = 0;
        b.click(30);
        assert(b.bar.value == 350, "without a viewport a page is a step");
    });
}

unittest
{
    // The thumb.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench((new Looks).down);
        b.bar.value = 200;
        assert(b.thumb == Rect(0, 50, 20, 50));

        b.input.onMouseMove(10, 75);
        assert(!b.bar.isDragging);
        b.input.onMouseDown(MouseButton.left, 10, 75);
        assert(b.bar.isDragging);
        b.input.onMouseMove(10, 76);
        b.input.onMouseMove(150, 100);
        assert(b.bar.value == 300);
        assert(b.bar.isDragging && !b.bar.isMouseOver);

        // Somebody else scrolls in between, and with the next move the thumb is where the
        // pointer is.
        b.bar.value = 0;
        b.input.onMouseMove(150, 101);
        assert(b.bar.value == 304 && b.thumb.y == 76);

        b.input.onMouseMove(10, -500);
        assert(b.bar.value == 0);
        b.input.onMouseMove(10, 5000);
        assert(b.bar.value == 600);
        b.input.onMouseUp(MouseButton.left, 10, 75);
        assert(b.bar.value == 200, "back where it was taken");
        assert(!b.bar.isDragging);

        // The thumb is taken away together with the rest of the template.
        assert(b.thumb.y == 50);
        b.input.onMouseMove(10, 75);
        b.input.onMouseDown(MouseButton.left, 10, 75);
        assert(b.bar.isDragging);
        b.bar.template_ = (new Looks).across;
        b.window.window.updateLayout();
        assert(!b.bar.isDragging && !b.window.platform.mouseCaptured);
    });
}

unittest
{
    // From left to right it is the other distance that counts.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench((new Looks).across);
        b.bar.orientation = Orientation.horizontal;
        b.bar.width = 200;
        b.bar.height = 20;
        assert(b.thumb == Rect(0, 0, 50, 20));

        b.input.onMouseMove(20, 10);
        b.input.onMouseDown(MouseButton.left, 20, 10);
        b.input.onMouseMove(70, 300);
        b.input.onMouseUp(MouseButton.left, 70, 300);
        assert(b.bar.value == 200 && b.thumb == Rect(50, 0, 50, 20));
    });
}

unittest
{
    // Somebody who scrolls something with it decides, and the value follows by its
    // binding, which the scroll bar never replaces.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.core.obj : ValueOrigin;

        auto b = Bench((new Looks).down);
        float offset = 0;

        void scrollTo(float where)
        {
            offset = where;
            b.bar.setValue(RangeBase.valueProperty, ValueOrigin.template_, Value(where));
        }

        b.host.addEventHandler(ScrollBar.scrollEvent, (Element sender, RoutedEventArgs args) {
            args.handled = true;

            // Nowhere but to whole hundreds.
            immutable wanted = (cast(ScrollEventArgs) args).value;
            scrollTo(cast(int) (wanted / 100) * 100);
        });

        b.click(230);
        assert(b.bar.value == 0);
        b.click(200);
        assert(b.bar.value == 200 && offset == 200);

        b.input.onMouseMove(10, 75);
        b.input.onMouseDown(MouseButton.left, 10, 75);
        b.input.onMouseMove(10, 112);
        assert(offset == 300 && b.bar.value == 300);
        b.input.onMouseMove(10, 125);
        assert(offset == 400);
        b.input.onMouseUp(MouseButton.left, 10, 125);

        assert(!b.bar.hasLocalValue(RangeBase.valueProperty));
        scrollTo(0);
        assert(b.thumb.y == 0);
    });
}

unittest
{
    // A held page goes on until the thumb has come to the mouse, and no further.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.core.threading.timer : DispatcherTimer;

        auto b = Bench((new Looks).down);
        b.bar.maximum = 1800;
        assert(b.thumb == Rect(0, 0, 20, 20));

        b.input.onMouseMove(10, 130);
        b.input.onMouseDown(MouseButton.left, 10, 130);
        assert(b.bar.value == 200);

        auto end = new DispatcherTimer;
        end.interval = 300.msecs;
        end.onTick ~= (DispatcherTimer timer) {
            timer.stop();
            d.shutdown();
        };
        end.start();
        pump(d);

        // The thumb is at 100 to 120, and the mouse at 110.
        assert(b.bar.value == 1000);
    });
}

unittest
{
    // What its parts do stays inside, whether it knows them or not.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto looks = new Looks;

        foreach (look; [looks.down, looks.bare])
        {
            auto b = Bench(look);
            int heard;
            foreach (event; [ButtonBase.clickEvent, Thumb.dragStartedEvent, Thumb.dragEvent, Thumb.dragEndedEvent])
                b.host.addEventHandler(event, (Element sender, RoutedEventArgs args) { ++heard; });

            b.click(10);
            b.click(230);
            b.input.onMouseMove(10, 30);
            b.input.onMouseDown(MouseButton.left, 10, 30);
            b.input.onMouseMove(10, 60);
            b.input.onMouseUp(MouseButton.left, 10, 60);
            assert(heard == 0);

            if (look is looks.bare)
                assert(b.bar.value == 0);
        }

        // And without a template it is as good as not there.
        auto b = Bench(null);
        b.click(10);
        assert(b.bar.value == 0);
    });
}

unittest
{
    // It leaves the keyboard where it is.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench((new Looks).down);
        auto field = new Button;
        field.margin = Thickness(50, 0, 0, 0);
        b.host.children.add(field);
        b.window.window.updateLayout();
        field.focus();

        foreach (y; [10, 45, 200, 230])
        {
            b.click(y);
            assert(field.isFocused);
        }

        assert(!b.bar.focusable);
    });
}

unittest
{
    import std.exception : assertThrown;

    auto bar = new ScrollBar;
    assert(bar.orientation == Orientation.vertical && bar.viewport == 0 && bar.step == 16);
    assertThrown(bar.viewport = -1);
    assertThrown(bar.step = float.nan);
}

unittest
{
    // One that follows something is not torn away from it by the user, even if nobody has
    // handled the event.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench((new Looks).down);
        auto source = new ScrollBar;
        source.maximum = 600;
        source.value = 100;

        bindProperty(b.bar, ScrollBar.valueProperty, source, ScrollBar.valueProperty);
        b.click(230);
        assert(b.bar.value == 100);
        source.value = 300;
        assert(b.bar.value == 300);

        // Both ways it takes the other along.
        bindProperty(b.bar, ScrollBar.valueProperty, source, ScrollBar.valueProperty, BindingMode.twoWay);
        b.click(230);
        assert(b.bar.value == 316 && source.value == 316);
    });
}
