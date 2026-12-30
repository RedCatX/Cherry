module cherry.ui.controls.scrollviewer_test;

/*
 * A scroll viewer in a window, with the scroll bars over the content and beside it.
 */

version (unittest):

import cherry.core.binding : BindingMode, bindProperty;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : withDispatcher;
import cherry.platform : systemWheelStep;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render : Point, Rect, Size, Thickness;
import cherry.platform.window : Key, ModifierKeys, MouseButton, PlatformWindowHost;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : onGotFocus, onKeyDown, onMouseWheel;
import cherry.ui.templates : Template;
import cherry.ui.testing : makeWindow, TestWindow;

private:

/// The looks to try it with.
class Looks
{
    Template bar, over, beside;

    this()
    {
        enum line = __LINE__ + 1;
        mixin(JuiceCompiler.loadFromText(q{Looks {
            // 10 wide, and the thumb goes over all of its length.
            bar: Template {
                target: ScrollBar,

                Track => track {
                    orientation: @orientation,
                    minimum: @minimum,
                    maximum: @maximum,
                    value: @value,
                    viewport: @viewport,
                    before: RepeatButton => pageBack { focusable: false, minWidth: 10, minHeight: 10 },
                    thumb: Thumb { minWidth: 10, minHeight: 10 },
                    after: RepeatButton => pageForward { focusable: false, minWidth: 10, minHeight: 10 }
                }
            },

            over: Template {
                target: ScrollViewer,

                Grid {
                    ScrollPresenter => presenter { margin: @padding }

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
            },

            beside: Template {
                target: ScrollViewer,

                Beside {
                    ScrollPresenter => presenter { }

                    ScrollBar => down {
                        Grid.column: 1,
                        visible: @isVerticalBarShown,
                        maximum: @{ extent.height - viewport.height },
                        viewport: @{ viewport.height },
                        value: @{ offset.y }
                    }
                    ScrollBar => across {
                        Grid.row: 1,
                        orientation: "horizontal",
                        visible: @isHorizontalBarShown,
                        maximum: @{ extent.width - viewport.width },
                        viewport: @{ viewport.width },
                        value: @{ offset.x }
                    }
                }
            }
        }}, "looks.juice", line));
    }
}

/// The rest of the room, with a column and a row at its edges as wide as what is in them.
class Beside : Grid
{
    this()
    {
        addColumn(GridLength.star);
        addColumn(GridLength.autoSize);
        addRow(GridLength.star);
        addRow(GridLength.autoSize);
    }
}

/// As large as it is told to be, whatever there is, and counts how often it is asked.
class Sheet : Element
{
    this(float width, float height)
    {
        _size = Size(width, height);
        _wanted = (Size room) => _size;
    }

    this(Size delegate(Size) wanted)
    {
        _wanted = wanted;
    }

    void resize(float width, float height)
    {
        _size = Size(width, height);
        invalidateMeasure();
    }

    int measured, placed;

protected:
    override Size measureOverride(Size availableSize)
    {
        ++measured;
        return _wanted(availableSize);
    }

    override Size arrangeOverride(Size finalSize)
    {
        ++placed;
        return finalSize;
    }

private:
    Size _size;
    Size delegate(Size) _wanted;
}

/// A window of 200 by 100 with a scroll viewer that fills it.
struct Bench
{
    TestWindow window;
    ScrollViewer viewer;
    Sheet sheet;

    this(Template function(Looks) look, Sheet sheet)
    {
        window = makeWindow();
        window.window.width = 200;
        window.window.height = 100;
        viewer = dressed(look);
        this.sheet = sheet;
        viewer.content = sheet;
        window.window.content = viewer;
        lay();
    }

    static ScrollViewer dressed(Template function(Looks) look)
    {
        auto looks = new Looks;
        auto viewer = new ScrollViewer;
        viewer.template_ = look(looks);
        viewer.applyTemplate();
        viewer.part!ScrollBar("down").template_ = looks.bar;
        viewer.part!ScrollBar("across").template_ = looks.bar;
        return viewer;
    }

    void lay() { window.window.updateLayout(); }

    @property PlatformWindowHost input() { return window.platform.host; }
    @property ScrollBar down() { return viewer.part!ScrollBar("down"); }
    @property ScrollBar across() { return viewer.part!ScrollBar("across"); }

    void wheel(float right, float down, ModifierKeys modifiers = ModifierKeys.none, int x = 50, int y = 50)
    {
        input.onMouseWheel(right, down, modifiers, x, y);
        lay();
    }

    /// Whether anybody had a use for the key.
    bool press(Key key, ModifierKeys modifiers = ModifierKeys.none)
    {
        immutable handled = input.onKeyDown(key, modifiers, false);
        lay();
        return handled;
    }

    void click(int x, int y)
    {
        input.onMouseMove(x, y);
        input.onMouseDown(MouseButton.left, x, y);
        input.onMouseUp(MouseButton.left, x, y);
        lay();
    }
}

/// So many rows, each as high as half of what is seen in a Bench.
StackPanel rows(int count)
{
    auto column = new StackPanel;
    foreach (i; 0 .. count)
        column.children.add(new Sheet(50, 50));
    return column;
}

Template over(Looks looks) { return looks.over; }
Template beside(Looks looks) { return looks.beside; }

/// How far a notch goes, with this much to be seen.
float notch(float seen)
{
    immutable distance = systemWheelStep().lines * 16.0f;
    return distance < seen ? distance : seen;
}

unittest
{
    // The content is as high as it wants to be and as wide as there is room, and the
    // offset says what of it is at the corner.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(50, 450));

        assert(b.viewer.extent == Size(50, 450) && b.viewer.viewport == Size(200, 100));
        assert(b.sheet.arrangedRect == Rect(0, 0, 200, 450));
        assert(b.viewer.isVerticalBarShown && !b.viewer.isHorizontalBarShown);

        b.viewer.offset = Point(0, 120);
        b.lay();
        assert(b.sheet.arrangedRect == Rect(0, -120, 200, 450));
        assert(b.down.value == 120 && b.down.maximum == 350 && b.down.viewport == 100);

        // Moved, and neither measured nor placed inside.
        assert(b.sheet.measured == 1 && b.sheet.placed == 1);

        // Between two pixels the content is not, but the offset is.
        b.viewer.offset = Point(0, 120.4f);
        b.lay();
        assert(b.sheet.arrangedRect.y == -120 && b.viewer.offset.y == 120.4f);
        b.viewer.offset = Point(0, 120.6f);
        b.lay();
        assert(b.sheet.arrangedRect.y == -121);

        // Only what is in the window can be hit, and what is seen reaches no further.
        b.viewer.padding = Thickness(0, 20, 0, 20);
        b.lay();
        assert(b.viewer.viewport == Size(200, 60));
        assert(b.window.window.hitTest(Point(50, 50)) is b.sheet);
        assert(b.window.window.hitTest(Point(50, 10)) !is b.sheet);
        b.window.window.updateReach();
        assert(b.viewer.part("presenter").lastReach == Rect(0, 20, 200, 60));
    });
}

unittest
{
    // Never beyond the end, and never forgotten.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import std.exception : assertThrown;

        auto viewer = Bench.dressed(&over);
        viewer.offset = Point(30, 300);
        assert(viewer.offset == Point(0, 0), "there is nothing in it yet");

        auto b = Bench(&over, new Sheet(50, 450));
        b.viewer.offset = Point(30, 300);
        b.lay();
        assert(b.viewer.offset == Point(0, 300), "it does not go to the side");

        b.sheet.resize(50, 250);
        b.lay();
        assert(b.viewer.offset.y == 150 && b.sheet.arrangedRect.y == -150 && b.down.value == 150);
        b.sheet.resize(50, 90);
        b.lay();
        assert(b.viewer.offset.y == 0 && b.sheet.arrangedRect == Rect(0, 0, 200, 100));
        assert(!b.viewer.isVerticalBarShown);
        b.sheet.resize(50, 1000);
        b.lay();
        assert(b.viewer.offset.y == 300 && b.sheet.arrangedRect.y == -300 && b.down.value == 300);

        // Assigned before the first layout.
        auto early = Bench.dressed(&over);
        early.offset = Point(0, 70);
        early.content = new Sheet(50, 450);
        b.window.window.content = early;
        b.lay();
        assert(early.offset.y == 70);

        // The end is where the content ends, also when it grows.
        early.offset = Point(0, float.infinity);
        assert(early.offset.y == 350);
        (cast(Sheet) early.childAt(0)).resize(50, 500);
        b.lay();
        assert(early.offset.y == 400);
        b.input.onMouseWheel(0, 1, ModifierKeys.none, 50, 50);
        (cast(Sheet) early.childAt(0)).resize(50, 600);
        b.lay();
        assert(early.offset.y == 500, "the wheel had nowhere to go, and has changed nothing");
        b.input.onMouseWheel(0, -1, ModifierKeys.none, 50, 50);
        immutable there = early.offset.y;
        assert(there == 500 - notch(100));
        (cast(Sheet) early.childAt(0)).resize(50, 700);
        b.lay();
        assert(early.offset.y == there);

        // However far the wheel turns, it goes to the end there is and no further.
        b.input.onMouseWheel(0, 30, ModifierKeys.none, 50, 50);
        assert(early.offset.y == 600);
        (cast(Sheet) early.childAt(0)).resize(50, 900);
        b.lay();
        assert(early.offset.y == 600);

        early.offset = Point(0, -float.infinity);
        assert(early.offset.y == 0);
        assertThrown(early.offset = Point(0, float.nan));
    });
}

unittest
{
    // What the four modes come to.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(500, 450));

        void check(ScrollBarMode mode, bool shown, bool scrolls, float height)
        {
            b.viewer.verticalBar = mode;
            b.viewer.offset = Point(0, 40);
            b.lay();
            assert(b.viewer.isVerticalBarShown == shown && b.down.visible == shown);
            assert((b.viewer.offset.y == 40) == scrolls);
            assert(b.sheet.actualHeight == height);
        }

        check(ScrollBarMode.off, false, false, 450);
        check(ScrollBarMode.hidden, false, true, 450);
        check(ScrollBarMode.asNeeded, true, true, 450);
        check(ScrollBarMode.always, true, true, 450);

        b.sheet.resize(500, 50);
        check(ScrollBarMode.always, true, false, 100);
        check(ScrollBarMode.asNeeded, false, false, 100);

        // Turned off it is at the top, and turned on again where it was.
        b.sheet.resize(500, 450);
        check(ScrollBarMode.asNeeded, true, true, 450);
        b.viewer.verticalBar = ScrollBarMode.off;
        assert(b.viewer.offset.y == 0);
        b.viewer.verticalBar = ScrollBarMode.hidden;
        assert(b.viewer.offset.y == 40);

        // Where it does not scroll the content is offered the room there is.
        Size offered;
        auto measured = new Sheet((Size room) { offered = room; return Size(10, 10); });
        b.viewer.content = measured;
        b.lay();
        assert(offered == Size(200, float.infinity));
        b.viewer.horizontalBar = ScrollBarMode.asNeeded;
        b.viewer.verticalBar = ScrollBarMode.off;
        b.lay();
        assert(offered == Size(float.infinity, 100));
    });
}

unittest
{
    // Both ways at once.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(500, 450));
        b.viewer.horizontalBar = ScrollBarMode.asNeeded;
        b.viewer.offset = Point(70, 90);
        b.lay();
        assert(b.viewer.isHorizontalBarShown && b.viewer.isVerticalBarShown);
        assert(b.sheet.arrangedRect == Rect(-70, -90, 500, 450));
        assert(b.across.value == 70 && b.across.maximum == 300 && b.down.value == 90);

        b.viewer.offset = Point(1000, 1000);
        b.lay();
        assert(b.viewer.offset == Point(300, 350));
    });
}

unittest
{
    // A scroll bar over the content comes and goes without a word to it.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(50, 450));
        assert(b.sheet.measured == 1);

        b.sheet.resize(50, 50);
        b.lay();
        b.sheet.resize(50, 450);
        b.lay();
        assert(b.sheet.measured == 3, "once for each change");
    });
}

unittest
{
    // One beside it takes room, and then the content is measured again.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        // A text of 10,000 square pixels, whatever its shape.
        auto b = Bench(&beside, new Sheet((Size room) => Size(100, 20_000 / room.width)));
        assert(!b.viewer.isVerticalBarShown && b.sheet.measured == 1 && b.viewer.viewport.width == 200);

        // Now it is higher than there is room for.
        auto text = new Sheet((Size room) => Size(100, 60_000 / room.width));
        b.viewer.content = text;
        b.lay();
        assert(b.viewer.isVerticalBarShown && text.measured == 2);
        assert(b.viewer.viewport == Size(190, 100) && text.actualWidth == 190);
        assert(b.down.arrangedRect == Rect(190, 0, 10, 100));

        // From then on once for a change.
        text.invalidateMeasure();
        b.lay();
        assert(text.measured == 3 && b.viewer.isVerticalBarShown);

        // One that takes room may be what makes the other one needed.
        auto sheet = new Sheet(195, 450);
        b.viewer.horizontalBar = ScrollBarMode.asNeeded;
        b.viewer.content = sheet;
        b.lay();
        assert(b.viewer.isVerticalBarShown && b.viewer.isHorizontalBarShown);
        assert(b.viewer.viewport == Size(190, 90));
        sheet.resize(195, 95);
        b.lay();
        assert(!b.viewer.isVerticalBarShown && !b.viewer.isHorizontalBarShown);
        assert(b.viewer.viewport == Size(200, 100));
        sheet.resize(205, 95);
        b.lay();
        assert(b.viewer.isVerticalBarShown && b.viewer.isHorizontalBarShown);
    });
}

unittest
{
    // A picture is lower when it is narrower.  Beside a scroll bar it fits and without one
    // it does not, and that has to come to an end.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&beside, new Sheet((Size room) => Size(room.width, room.width * 0.51f)));
        assert(b.viewer.isVerticalBarShown && b.viewer.viewport.width == 190);

        foreach (i; 0 .. 3)
        {
            b.sheet.invalidateMeasure();
            b.lay();
            assert(b.viewer.isVerticalBarShown && b.viewer.isMeasureValid);
        }
    });
}

unittest
{
    // The wheel: as many lines as the user has set, and never more than a page.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(500, 2000));
        b.viewer.horizontalBar = ScrollBarMode.hidden;
        b.lay();
        immutable step = notch(100);

        b.wheel(0, 1);
        assert(b.viewer.offset == Point(0, step) && b.sheet.arrangedRect.y == -step);
        b.wheel(0, 0.25f);
        assert(b.viewer.offset.y == step * 1.25f);
        b.wheel(0, -3);
        assert(b.viewer.offset.y == 0);

        b.wheel(0.5f, 0);
        assert(b.viewer.offset.x > 0 && b.viewer.offset.y == 0);
        b.viewer.offset = Point(0, 0);
        b.wheel(0, 0.5f);
        b.wheel(0.5f, 0);
        immutable there = b.viewer.offset;
        assert(there.x > 0 && there.y == step / 2);
        b.wheel(0, 0.5f, ModifierKeys.shift);
        assert(b.viewer.offset == Point(2 * there.x, there.y), "to the side, as a wheel that can tilt");
        b.wheel(0, 1, ModifierKeys.control);
        assert(b.viewer.offset == Point(2 * there.x, there.y));
        b.viewer.offset = Point(0, 0);

        // Never so far that something is not seen.
        b.window.window.height = 20;
        b.lay();
        b.wheel(0, 1, ModifierKeys.none, 50, 5);
        assert(b.viewer.offset.y == 20);
    });
}

unittest
{
    // One in another: at its end it leaves the wheel to the one around it.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto inner = Bench.dressed(&over);
        inner.content = new Sheet(50, 100);
        inner.height = 80;
        inner.verticalAlignment = VerticalAlignment.top;

        auto column = new StackPanel;
        column.children.add(inner);
        column.children.add(new Sheet(50, 600));

        auto b = Bench(&over, null);
        b.viewer.content = column;
        b.lay();

        int left;
        b.window.window.onMouseWheel ~= (Element sender, RoutedEventArgs args) { ++left; };

        b.wheel(0, 0.1f, ModifierKeys.none, 50, 5);
        assert(inner.offset.y > 0 && b.viewer.offset.y == 0);
        b.wheel(0, 5, ModifierKeys.none, 50, 5);
        assert(inner.offset.y == 20 && b.viewer.offset.y == 0);
        b.wheel(0, 0.1f, ModifierKeys.none, 50, 5);
        assert(inner.offset.y == 20 && b.viewer.offset.y > 0 && left == 0);

        // And the one around it leaves it to the window.
        b.viewer.offset = Point(0, 0);
        inner.offset = Point(0, 0);
        b.lay();
        b.wheel(0, -1, ModifierKeys.none, 50, 5);
        assert(left == 1);
    });
}

unittest
{
    // What the user does with a scroll bar.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(1000, 500));
        b.viewer.horizontalBar = ScrollBarMode.asNeeded;
        b.lay();

        // The thumb is 20 of the 100 there are.
        b.input.onMouseMove(195, 10);
        b.input.onMouseDown(MouseButton.left, 195, 10);
        b.input.onMouseMove(195, 30);
        assert(b.viewer.offset == Point(0, 100));
        b.lay();
        assert(b.sheet.arrangedRect.y == -100);
        b.input.onMouseUp(MouseButton.left, 195, 30);

        // The other one, a page.
        b.input.onMouseMove(150, 95);
        b.input.onMouseDown(MouseButton.left, 150, 95);
        b.input.onMouseUp(MouseButton.left, 150, 95);
        assert(b.viewer.offset == Point(200, 100));

        // The wheel moves the thumb after that as well.
        b.wheel(0, -20);
        assert(b.down.value == 0 && b.across.value == 200);
    });
}

unittest
{
    // A scroll bar in the content is somebody else's.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto foreign = new ScrollBar;
        foreign.template_ = (new Looks).bar;
        foreign.width = 20;
        foreign.height = 500;
        foreign.horizontalAlignment = HorizontalAlignment.left;

        auto b = Bench(&over, null);
        b.viewer.content = foreign;
        b.lay();

        b.input.onMouseMove(10, 80);
        b.input.onMouseDown(MouseButton.left, 10, 80);
        b.input.onMouseUp(MouseButton.left, 10, 80);
        assert(foreign.value == 16 && b.viewer.offset == Point(0, 0));
    });
}

unittest
{
    // Another template, and it is where it was.  Without one it is a frame around the
    // content that does not scroll.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(50, 450));
        b.viewer.offset = Point(0, 200);
        b.lay();

        auto former = b.viewer.part!ScrollPresenter("presenter");
        b.viewer.template_ = (new Looks).beside;
        b.lay();
        assert(b.viewer.offset.y == 200 && b.sheet.arrangedRect.y == -200);
        assert(former.visualChildCount == 0 && b.sheet.parent is b.viewer);

        b.viewer.template_ = null;
        b.lay();
        assert(b.viewer.extent == Size(0, 0) && b.viewer.offset.y == 0);
        assert(b.sheet.visualParent is b.viewer && b.sheet.arrangedRect.y <= 0);

        b.viewer.template_ = (new Looks).over;
        b.lay();
        assert(b.viewer.offset.y == 200 && b.sheet.arrangedRect.y == -200);

        // Nothing in it.
        b.viewer.content = null;
        b.lay();
        assert(b.viewer.extent == Size(0, 0) && b.viewer.offset.y == 0);
        assert(!b.viewer.isVerticalBarShown);

        // And words are a content as well.
        b.viewer.content = "word";
        b.lay();
        assert(b.viewer.extent.height > 0);
    });
}

unittest
{
    // In a StackPanel it is as high as its content, and has nothing to scroll.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto viewer = Bench.dressed(&beside);
        viewer.content = new Sheet(50, 450);
        auto column = new StackPanel;
        column.children.add(viewer);

        auto w = makeWindow();
        w.window.content = column;
        w.window.updateLayout();
        assert(viewer.actualHeight == 450 && !viewer.isVerticalBarShown);
    });
}

unittest
{
    // An element that is out of sight comes to the nearer edge, one that is seen stays.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, null);
        auto column = rows(20);
        b.viewer.content = column;
        b.lay();

        void check(int row, float offset)
        {
            column.childAt(row).bringIntoView();
            b.lay();
            assert(b.viewer.offset == Point(0, offset));
        }

        check(5, 200);
        check(4, 200);
        check(5, 200);
        check(1, 50);
        check(19, 900);
        check(0, 0);

        // A part of one.
        column.childAt(10).bringIntoView(Rect(0, 10, 50, 5));
        b.lay();
        assert(b.viewer.offset.y == 415);
        column.childAt(2).bringIntoView(Rect(0, 10, 50, 5));
        b.lay();
        assert(b.viewer.offset.y == 110);

        // One that there is not enough room for shows as much as it can.
        (cast(Sheet) column.childAt(10)).resize(50, 300);
        check(10, 500);
        b.viewer.offset = Point(0, 600);
        check(10, 600);
        b.viewer.offset = Point(0, 1000);
        check(10, 700);

        // It happens when everything has its place, not before.
        b.viewer.offset = Point(0, 0);
        auto late = new Sheet(50, 50);
        column.children.add(late);
        late.bringIntoView();
        assert(b.viewer.offset.y == 0);
        b.lay();
        assert(b.viewer.offset.y == 1200 && b.sheet is null);

        // And everything has it only when nobody changes anything any more.
        auto last = new Sheet(50, 50);
        last.onSizeChanged ~= (Element sender, RoutedEventArgs args) {
            if (last.actualHeight == 50)
                (cast(Sheet) column.childAt(0)).resize(50, 80);
        };
        column.children.add(last);
        last.bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 1280);
        last.detach();
        (cast(Sheet) column.childAt(0)).resize(50, 50);
        b.lay();
        assert(b.viewer.offset.y == 1200);

        // Several at once end with the last, by the way of the others.
        column.childAt(3).bringIntoView();
        column.childAt(6).bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 250);

        // What has no place is nowhere to go to.
        late.visible = false;
        late.bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 250);
        late.detach();
        late.bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 250);

        // Kept at the end it stays there, also by what is seen there.
        b.viewer.offset = Point(0, float.infinity);
        b.lay();
        column.childAt(19).bringIntoView();
        b.lay();
        column.children.add(new Sheet(50, 50));
        b.lay();
        assert(b.viewer.offset.y == 1200);
    });
}

unittest
{
    // What an element draws around itself is to be seen as well.  Looking for it is no
    // reason to forget what was there before.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        static class Framed : Sheet
        {
            this() { super(50, 50); }

            override @property Rect renderBounds()
            {
                return Rect(-3, -4, actualWidth + 6, actualHeight + 9);
            }
        }

        auto b = Bench(&over, null);
        auto framed = new Framed;
        framed.margin = Thickness(0, 500, 0, 0);
        framed.verticalAlignment = VerticalAlignment.top;
        auto board = new Grid;
        board.height = 1000;
        board.children.add(framed);
        b.viewer.content = board;
        b.lay();

        framed.bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 455);
        b.viewer.offset = Point(0, 1000);
        framed.bringIntoView();
        b.lay();
        assert(b.viewer.offset.y == 496);
        framed.bringIntoView(Rect(0, 0, 50, 50));
        b.lay();
        assert(b.viewer.offset.y == 496);

        // Ten pixels down, all of it inside of what is seen.
        framed.margin = Thickness(0, 510, 0, 0);
        framed.bringIntoView();
        b.window.platform.invalidatedRegions = null;
        b.lay();
        assert(b.viewer.offset.y == 496);
        assert(b.window.platform.invalidatedUnion == Rect(-3, 0, 206, 69).intersect(Rect(0, 0, 200, 100)));
    });
}

unittest
{
    // To the side as well, and past whatever is around the presenter.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto far = new Sheet(50, 50);
        far.margin = Thickness(400, 300, 0, 0);
        far.horizontalAlignment = HorizontalAlignment.left;
        far.verticalAlignment = VerticalAlignment.top;
        auto board = new Grid;
        board.children.add(far);

        auto b = Bench(&over, null);
        b.viewer.padding = Thickness(10, 20, 10, 20);
        b.viewer.content = board;
        b.lay();
        far.bringIntoView();
        b.lay();
        assert(b.viewer.offset == Point(0, 290), "it goes only where it may");

        b.viewer.horizontalBar = ScrollBarMode.hidden;
        b.lay();
        far.bringIntoView();
        b.lay();
        assert(b.viewer.offset == Point(270, 290));
        assert(far.toRootSpace(Point(0, 0)) == Point(140, 30));
    });
}

unittest
{
    // One in another: both go there, and the outer one no further than to what can be seen.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto inner = Bench.dressed(&over);
        auto list = rows(10);
        inner.content = list;
        inner.height = 80;

        auto column = rows(10);
        column.children.insert(inner, 6);

        auto b = Bench(&over, null);
        b.viewer.content = column;
        b.lay();

        list.childAt(4).bringIntoView();
        b.lay();
        assert(inner.offset.y == 170 && b.viewer.offset.y == 280);
        assert(list.childAt(4).toRootSpace(Point(0, 0)).y == 50);

        // Two in the same turn, the second when the first has moved both.
        b.viewer.offset = Point(0, 0);
        inner.offset = Point(0, 0);
        b.lay();
        list.childAt(9).bringIntoView();
        list.childAt(0).bringIntoView();
        b.lay();
        assert(inner.offset.y == 0 && b.viewer.offset.y == 280);
        assert(list.childAt(0).toRootSpace(Point(0, 0)).y == 20);

        // Higher than there is room for, only what is seen of it counts outside.
        (cast(Sheet) list.childAt(9)).resize(50, 400);
        b.viewer.offset = Point(0, 0);
        b.lay();
        list.childAt(9).bringIntoView();
        b.lay();
        assert(inner.offset.y == 450 && b.viewer.offset.y == 280);
    });
}

unittest
{
    // What gets the keyboard by the keyboard is scrolled to, and what is clicked is not.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, null);
        auto column = rows(20);
        foreach (i; 0 .. 20)
            column.childAt(i).focusable = true;
        b.viewer.content = column;
        b.lay();

        foreach (i; 0 .. 3)
            assert(b.press(Key.tab));
        assert(column.childAt(2).isFocused && b.viewer.offset.y == 50);
        b.press(Key.tab, ModifierKeys.shift);
        b.press(Key.tab, ModifierKeys.shift);
        b.press(Key.tab, ModifierKeys.shift);
        assert(column.childAt(19).isFocused && b.viewer.offset.y == 900);

        // Tab comes round to the one there is, wherever that has gone.
        foreach (i; 0 .. 19)
            column.childAt(i).isTabStop = false;
        b.viewer.offset = Point(0, 0);
        b.press(Key.tab);
        assert(column.childAt(19).isFocused && b.viewer.offset.y == 900);

        // Back in the window everything is as it was left.
        b.viewer.offset = Point(0, 0);
        b.input.onFocusChanged(false);
        b.input.onFocusChanged(true);
        b.lay();
        assert(column.childAt(19).isFocused && b.viewer.offset.y == 0);

        // Whoever hands the keyboard on is not the one to be seen.
        column.childAt(18).isTabStop = true;
        column.childAt(18).onGotFocus ~= (Element sender, RoutedEventArgs args) {
            column.childAt(10).focus();
        };
        b.press(Key.tab, ModifierKeys.shift);
        assert(column.childAt(10).isFocused && b.viewer.offset.y == 450);

        b.viewer.offset = Point(0, 25);
        b.lay();
        b.input.onMouseMove(50, 10);
        b.input.onMouseDown(MouseButton.left, 50, 10);
        assert(column.childAt(0).focus());
        b.lay();
        assert(b.viewer.offset.y == 25);
    });
}

unittest
{
    // The keys.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, null);
        auto field = new Sheet(500, 450);
        field.focusable = true;
        b.viewer.content = field;
        b.viewer.horizontalBar = ScrollBarMode.asNeeded;
        b.lay();
        assert(!b.press(Key.down), "nobody has the keyboard");
        field.focus();

        void check(Key key, float x, float y, ModifierKeys modifiers = ModifierKeys.none)
        {
            immutable before = b.viewer.offset;
            immutable handled = b.press(key, modifiers);
            assert(b.viewer.offset == Point(x, y));
            assert(handled == (before != b.viewer.offset), "one that did nothing is for others");
        }

        check(Key.up, 0, 0);
        check(Key.down, 0, 16);
        check(Key.right, 16, 16);
        check(Key.pageDown, 16, 116);
        check(Key.left, 0, 116);
        check(Key.left, 0, 116);
        check(Key.up, 0, 100);
        check(Key.pageUp, 0, 0);
        check(Key.end, 0, 350);
        check(Key.down, 0, 350);
        check(Key.pageDown, 0, 350);
        check(Key.end, 0, 350);
        check(Key.home, 0, 0);
        check(Key.end, 0, 350, ModifierKeys.control);
        check(Key.home, 0, 0, ModifierKeys.control);

        check(Key.down, 0, 0, ModifierKeys.control);
        check(Key.down, 0, 0, ModifierKeys.shift);
        check(Key.pageDown, 0, 0, ModifierKeys.alt);
        check(Key.end, 0, 0, ModifierKeys.shift);
        check(Key.a, 0, 0);

        // Along the content is to the side if it goes nowhere else.
        b.viewer.verticalBar = ScrollBarMode.off;
        b.lay();
        check(Key.pageDown, 200, 0);
        check(Key.end, 300, 0);
        check(Key.home, 0, 0);
        check(Key.down, 0, 0);

        // At the end it does not hold on to a place beyond it.
        b.viewer.verticalBar = ScrollBarMode.asNeeded;
        b.lay();
        check(Key.end, 0, 350);
        field.resize(500, 600);
        b.lay();
        assert(b.viewer.offset.y == 350);

        // Whoever wants a key for itself has it.
        field.onKeyDown ~= (Element sender, RoutedEventArgs args) { args.handled = true; };
        b.press(Key.home);
        assert(b.viewer.offset.y == 350);
    });
}

unittest
{
    // A click on what has no use for it gives the viewer the keyboard, if it scrolls.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto inner = Bench.dressed(&over);
        auto text = new Sheet(50, 200);
        inner.content = text;
        inner.height = 80;

        auto column = rows(10);
        column.children.insert(inner, 0);

        auto b = Bench(&over, null);
        b.viewer.content = column;
        b.lay();
        b.press(Key.tab);
        assert(!inner.isFocused && !b.viewer.isFocused, "Tab passes them by");

        b.click(50, 40);
        assert(inner.isFocused && !inner.isFocusVisible);
        b.press(Key.end);
        assert(inner.offset.y == 120 && b.viewer.offset.y == 0);
        b.press(Key.end);
        assert(b.viewer.offset.y == 480, "at its end it is the turn of the one around it");

        b.viewer.offset = Point(0, 0);
        text.resize(50, 60);
        b.viewer.focus();
        b.lay();
        b.click(50, 40);
        assert(b.viewer.isFocused, "nothing to scroll in the inner one");

        inner.isTabStop = true;
        b.press(Key.tab);
        assert(inner.isFocused);
    });
}

unittest
{
    // A viewer that follows another one goes on doing so, whatever the user does with it,
    // and leaves the wheel to what it is in.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(50, 450));
        auto other = Bench(&over, new Sheet(50, 450));
        other.viewer.offset = Point(0, 100);

        int left;
        b.window.window.onMouseWheel ~= (Element sender, RoutedEventArgs args) { ++left; };

        bindProperty(b.viewer, ScrollViewer.offsetProperty, other.viewer, ScrollViewer.offsetProperty);
        b.lay();
        assert(b.viewer.offset.y == 100);

        b.wheel(0, 1);
        assert(b.viewer.offset.y == 100 && left == 1);
        b.click(195, 95);
        assert(b.viewer.offset.y == 100 && b.down.value == 100);

        other.viewer.offset = Point(0, 200);
        b.lay();
        assert(b.viewer.offset.y == 200 && b.down.value == 200);

        // Both ways each of them scrolls the other.
        bindProperty(b.viewer, ScrollViewer.offsetProperty, other.viewer, ScrollViewer.offsetProperty,
                     BindingMode.twoWay);
        b.wheel(0, 1);
        assert(b.viewer.offset.y == 200 + notch(100) && other.viewer.offset == b.viewer.offset);
        assert(left == 1);
    });
}

unittest
{
    // Radio buttons keep the arrows to themselves, and the one they come to is brought into
    // view.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto b = Bench(&over, new Sheet(50, 50));
        auto column = new StackPanel;
        foreach (i; 0 .. 6)
        {
            auto button = new RadioButton;
            button.height = 50;
            column.children.add(button);
        }
        b.viewer.content = column;
        b.lay();

        column.childAt(0).focus();
        assert(b.press(Key.down) && b.viewer.offset.y == 0);
        assert(b.press(Key.down) && column.childAt(2).isFocused);
        assert(b.viewer.offset.y >= 50 && b.viewer.offset.y < 60);

        // Round to the last one and back.
        b.press(Key.up);
        b.press(Key.up);
        assert(column.childAt(0).isFocused && b.viewer.offset.y == 0);
        b.press(Key.up);
        assert(column.childAt(5).isFocused && b.viewer.offset.y == 200);
    });
}
