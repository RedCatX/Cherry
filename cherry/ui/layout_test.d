module cherry.ui.layout_test;

/*
 * A pass of layout does only what is needed after a change.  What it comes to has to
 * be the same as if everything had been measured and placed anew.
 */

version (unittest):

import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : withDispatcher;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;

import std.random : Mt19937, uniform;

private:

/// Counts how often its children are placed.
class Counting : StackPanel
{
    int placed;

protected:
    override Size arrangeOverride(Size finalSize)
    {
        ++placed;
        return super.arrangeOverride(finalSize);
    }
}

/// Where everything under an element is, and how much of it is to be seen there.
string places(Element element)
{
    import std.array : appender;
    import std.format : formattedWrite;

    auto all = appender!string;

    void add(Element each)
    {
        // Named by the way to it, so that a difference says where it is.
        all.formattedWrite("%s %s %s\n", each.arrangedRect, each.lastReach,
                           Size(each.actualWidth, each.actualHeight));

        // What is in something hidden is not laid out before it is shown.
        if (each.visible)
            foreach (i; 0 .. each.visualChildCount)
                add(cast(Element) each.visualChild(i));
    }

    add(element);
    return all.data;
}

/// Has all of it measured and placed anew.
void startOver(Element element)
{
    element.invalidateMeasure();
    element.invalidateArrange();
    element.invalidateVisual();

    foreach (i; 0 .. element.visualChildCount)
        startOver(cast(Element) element.visualChild(i));
}

unittest
{
    // An element that only comes to another place takes what is in it along.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto root = new TestContainer;
        auto rows = new Counting;
        auto row = new Counting;
        auto leaf = new Element;
        leaf.height = 10;

        root.children.add(rows);
        rows.children.add(row);
        row.children.add(leaf);

        void place(float x, float y, float width, float height)
        {
            root.measure(Size(200, 100));
            rows.measure(Size(width, height));
            rows.arrange(Rect(x, y, width, height));
        }

        root.measure(Size(200, 100));
        root.arrange(Rect(0, 0, 200, 100));
        assert(rows.placed == 1 && row.placed == 1);

        int resized;
        rows.onSizeChanged ~= (Element sender, RoutedEventArgs args) { ++resized; };

        place(0, -30, 200, 100);
        assert(rows.placed == 1 && row.placed == 1);
        assert(rows.arrangedRect == Rect(0, -30, 200, 100) && resized == 0);
        assert(rows.isArrangeValid);

        // Back again, and to where it is.
        place(0, 0, 200, 100);
        place(0, 0, 200, 100);
        assert(rows.placed == 1 && rows.arrangedRect == Rect(0, 0, 200, 100));

        // Another size is another matter, for as far down as it goes.
        place(0, -30, 150, 100);
        assert(rows.placed == 2 && row.placed == 2 && leaf.actualWidth == 150 && resized == 1);

        // And so is a change inside.
        row.invalidateArrange();
        rows.invalidateArrange();
        place(0, -40, 150, 100);
        assert(rows.placed == 3 && row.placed == 3);
    });
}

unittest
{
    // The rows below one that grows are not placed anew inside.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto list = new Counting;
        Counting[] rows;

        foreach (i; 0 .. 5)
        {
            auto row = new Counting;
            auto leaf = new Element;
            leaf.height = 10;
            row.children.add(leaf);
            list.children.add(row);
            rows ~= row;
        }

        void lay()
        {
            list.measure(Size(100, 500));
            list.arrange(Rect(0, 0, 100, 500));
        }

        lay();
        (cast(Element) rows[1].visualChild(0)).height = 25;
        lay();

        foreach (i, row; rows)
            assert(row.placed == (i == 1 ? 2 : 1));

        assert(rows[4].arrangedRect == Rect(0, 55, 100, 10));
    });
}

unittest
{
    // Whatever is done to a tree, and however little of it is laid out for that, it
    // ends up as if it had been laid out from the start.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import std.conv : text;

        foreach (seed; 0 .. 60)
        {
            auto random = Mt19937(seed);
            int any(int from, int to) { return uniform(from, to, random); }

            auto root = new TestContainer;
            Panel[] panels;
            Element[] all;

            Element make()
            {
                Element made;

                final switch (any(0, 6))
                {
                    case 0:
                        auto stack = new StackPanel;
                        stack.spacing = any(0, 4);
                        if (any(0, 3) == 0)
                            stack.orientation = Orientation.horizontal;
                        panels ~= stack;
                        made = stack;
                        break;
                    case 1:
                        auto grid = new Grid;
                        foreach (i; 0 .. any(0, 3))
                            grid.addRow([GridLength.autoSize, GridLength.star(1), GridLength(17)][any(0, 3)]);
                        panels ~= grid;
                        made = grid;
                        break;
                    case 2:
                        auto border = new Border;
                        border.borderThickness = Thickness(any(0, 3));
                        border.padding = Thickness(any(0, 5));
                        auto inner = new StackPanel;
                        border.child = inner;
                        panels ~= inner;
                        all ~= inner;
                        made = border;
                        break;
                    case 3:
                        auto button = new Button;
                        button.content = "word";
                        made = button;
                        break;
                    case 4, 5:
                        made = new Element;
                        made.height = any(3, 30);
                        if (any(0, 2))
                            made.width = any(3, 60);
                        break;
                }

                all ~= made;
                return made;
            }

            auto first = new StackPanel;
            root.children.add(first);
            panels ~= first;
            all ~= first;

            foreach (i; 0 .. 12)
                panels[any(0, cast(int) panels.length)].children.add(make());

            void change()
            {
                auto element = all[any(0, cast(int) all.length)];

                final switch (any(0, 9))
                {
                    case 0:
                        element.margin = Thickness(any(-4, 12), any(-4, 12), any(0, 9), any(0, 9));
                        break;
                    case 1:
                        element.height = any(1, 50);
                        break;
                    case 2:
                        element.width = any(1, 90);
                        break;
                    case 3:
                        element.visible = !element.visible;
                        break;
                    case 4:
                        element.verticalAlignment = [VerticalAlignment.top, VerticalAlignment.center,
                            VerticalAlignment.bottom, VerticalAlignment.stretch][any(0, 4)];
                        break;
                    case 5:
                        element.horizontalAlignment = [HorizontalAlignment.left, HorizontalAlignment.center,
                            HorizontalAlignment.right, HorizontalAlignment.stretch][any(0, 4)];
                        break;
                    case 6:
                        element.minHeight = any(0, 30);
                        break;
                    case 7:
                        element.maxWidth = any(10, 120);
                        break;
                    case 8:
                        if (auto stack = cast(StackPanel) element)
                            stack.spacing = any(-2, 6);
                        break;
                }
            }

            void lay()
            {
                root.measure(Size(150, 120));
                root.arrange(Rect(0, 0, 150, 120));
                root.updateLayout();
                root.updateReach();
            }

            lay();

            foreach (step; 0 .. 25)
            {
                foreach (i; 0 .. any(1, 4))
                    change();

                lay();
                immutable little = places(root);

                startOver(root);
                lay();
                assert(places(root) == little, text("seed ", seed, ", step ", step));
            }
        }
    });
}
