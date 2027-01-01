module cherry.ui.repaint_test;

/*
 * The one thing that must hold however little of a window is drawn: the picture is
 * the one that drawing all of it would have given.  And the same for the mouse, which
 * is not looked for where nothing is drawn: it finds what it would have found.
 */

version (unittest):

import cherry.core.binding;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.property : Property, PropertyMetadata;
import cherry.core.rtti : getRtti;
import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : withDispatcher;
import cherry.core.value : Value;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render;
import cherry.ui.controls.border : Border;
import cherry.ui.controls.scrollpresenter : ScrollPresenter;
import cherry.ui.controls.scrollviewer : ScrollBarMode, ScrollViewer;
import cherry.ui.controls.stackpanel : StackPanel;
import cherry.ui.controls.textblock : TextBlock;
import cherry.ui.element : Element, HorizontalAlignment, TestContainer, VerticalAlignment;
import cherry.ui.layout : LayoutManager;
import cherry.ui.media.brush : Brush, LinearGradientBrush, RadialGradientBrush, SolidColorBrush;
import cherry.ui.media.pen : Pen;
import cherry.ui.templates : Template;
import cherry.ui.visual : Visual;

import std.random : Mt19937, uniform;

private:

// The size of the picture.
enum across = 96;
enum down = 72;

/// A paint that is a number.  Two of them never look the same.
final class Mark : SolidPaint
{
    this(uint number) { this.number = number; }

    @property Color color() const { return Color.black; }
    @property ulong revision() const { return 1; }

    immutable uint number;
}

/**
 * A picture on which every drop of paint leaves a trace.  A pixel is no colour but
 * the history of what was drawn on it since it was last cleared, in what order and
 * under which opacity, so that nothing drawn twice or left out can look right.
 */
final class Canvas : DrawingContext
{
    this(int width = across, int height = down)
    {
        _width = width;
        _height = height;
        pixels = new uint[width * height];
    }

    uint[] pixels;

    /// How many times something was drawn.
    int drawn;

    void clear(Color color)
    {
        paint(Rect(0, 0, _width, _height), 0, true);
    }

    void fillRectangle(Rect rect, Paint paint)
    {
        fill(rect, paint);
    }

    void pushTransform(Matrix transform) { _transforms ~= transform * currentTransform; }
    void popTransform() { _transforms = _transforms[0 .. $ - 1]; }

    @property Matrix currentTransform()
    {
        return _transforms.length ? _transforms[$ - 1] : Matrix.identity;
    }

    void pushClip(Rect region)
    {
        _clips ~= placed(region).intersect(clip);
    }

    void popClip() { _clips = _clips[0 .. $ - 1]; }

    void pushOpacity(float opacity) { _fades ~= cast(uint)(opacity * 1000); }
    void popOpacity() { _fades = _fades[0 .. $ - 1]; }

    void fillRoundedRectangle(Rect rect, float x, float y, Paint paint) { fill(rect, paint, x, y); }
    void fillPolygon(const(Point)[] points, Paint paint) { fill(Rect.around(points), paint); }

    void drawRoundedRectangle(Rect rect, float x, float y, Stroke stroke)
    {
        immutable half = stroke.thickness / 2;
        fill(Rect(rect.x - half, rect.y - half, rect.width + 2 * half, rect.height + 2 * half),
             stroke.paint, x, y, half);
    }

    void drawText(TextLayout layout, Point origin, Paint paint)
    {
        immutable ink = layout.ink;
        fill(Rect(origin.x + ink.x, origin.y + ink.y, ink.width, ink.height), paint);
    }

    void drawRectangle(Rect rect, Stroke stroke) { assert(false); }
    void fillEllipse(Rect bounds, Paint paint) { assert(false); }
    void drawEllipse(Rect bounds, Stroke stroke) { assert(false); }
    void drawLine(Point from, Point to, Stroke stroke) { assert(false); }

private:
    /// Nothing here is ever scaled or turned.
    Rect placed(Rect rect)
    {
        immutable corner = currentTransform.transform(Point(rect.x, rect.y));
        return Rect(corner.x, corner.y, rect.width, rect.height);
    }

    @property Rect clip()
    {
        return _clips.length ? _clips[$ - 1] : Rect(0, 0, _width, _height);
    }

    /// Something that fills this place, or some of it: what it is like is in the numbers.
    void fill(Rect rect, Paint paint, float[] numbers...)
    {
        ++drawn;
        rect = placed(rect);

        if (auto mark = cast(Mark) paint)
        {
            this.paint(rect, mark.number, false);
            return;
        }

        // Any other one is told by which object it is, and how often that has changed.
        auto number = cast(uint) (cast(Object) paint).toHash + 31 * cast(uint) paint.revision;
        foreach (part; [rect.x, rect.y, rect.width, rect.height] ~ numbers)
            number = number * 31 + *cast(uint*) &part;

        this.paint(rect.whole, number, false);
    }

    void paint(Rect area, uint number, bool afresh)
    {
        area = area.intersect(clip);

        foreach (fade; _fades)
            number = number * 31 + fade;

        foreach (y; cast(int) area.y .. cast(int) area.bottom)
            foreach (ref pixel; pixels[y * _width + cast(int) area.x .. y * _width + cast(int) area.right])
                pixel = afresh ? 0 : pixel * 16_777_619 + number;
    }

    int      _width, _height;
    Matrix[] _transforms;
    Rect[]   _clips;
    uint[]   _fades;
}

/// The pixels it covers, if only in part.
Rect whole(Rect rect)
{
    import std.math : ceil, floor;

    immutable x = floor(rect.x), y = floor(rect.y);
    return Rect(x, y, ceil(rect.right) - x, ceil(rect.bottom) - y);
}

/// Something to be seen, which may draw outside of its own bounds.
class Box : TestContainer
{
    this(uint number)
    {
        this.number = number;
        _mark = new Mark(number);
        horizontalAlignment = HorizontalAlignment.left;
        verticalAlignment = VerticalAlignment.top;
    }

    immutable uint number;

    /// How far it draws beyond its bounds.
    int beyond;

    void recolor(uint number)
    {
        _mark = new Mark(number);
        invalidateVisual();
    }

    override @property Rect renderBounds()
    {
        return Rect(-beyond, -beyond, actualWidth + 2 * beyond, actualHeight + 2 * beyond);
    }

    protected override void onRender(DrawingContext context)
    {
        context.fillRectangle(renderBounds, _mark);
    }

private:
    Mark _mark;
}

/// The top of a tree, with a picture that is drawn in parts.
final class Surface : TestContainer
{
    Canvas canvas;
    Region waiting;

    this()
    {
        canvas = new Canvas;
    }

    override void repaintAsRoot(Rect region)
    {
        waiting.add(region);
    }

    /// Lays out and draws what has to be drawn, as a window does.
    void frame()
    {
        measure(Size(across, down));
        arrange(Rect(0, 0, across, down));
        updateLayout();

        foreach (part; waiting.rects)
            draw(part);

        waiting = Region.init;
    }

    /// Draws a part as things are, laid out or not.
    void draw(Rect part)
    {
        canvas.pushClip(part);
        canvas.clear(Color.white);
        renderSubtree(canvas, part);
        canvas.popClip();
    }

    /// Whether the picture is what drawing all of it gives.
    bool isRight()
    {
        auto whole = new Canvas;
        renderSubtree(whole);
        return whole.pixels == canvas.pixels;
    }
}

/// Whether what is found at these points is what a search everywhere finds.
bool isFound(Visual top, Point[] points...)
{
    static void forget(Visual visual)
    {
        visual.forgetReach();
        foreach (i; 0 .. visual.visualChildCount)
            forget(visual.visualChild(i));
    }

    Visual[] found;
    foreach (point; points)
        found ~= top.hitTest(point);

    forget(top);
    scope (exit) top.updateReach();

    foreach (i, point; points)
        if (top.hitTest(point) !is found[i])
            return false;

    return true;
}

unittest
{
    // Whatever is done to a tree, in whatever order, several things at a time.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import std.conv : text;

        foreach (seed; 0 .. 40)
        {
            auto random = Mt19937(seed);
            int any(int from, int to) { return uniform(from, to, random); }

            auto surface = new Surface;
            Box[] boxes;
            uint numbers = 1;

            // Those not in the tree at the moment are kept to be put back.
            Box[] aside;

            TestContainer place()
            {
                immutable i = any(-1, cast(int) boxes.length);
                return i < 0 ? surface : boxes[i];
            }

            bool isWithin(Element element, Element above)
            {
                for (auto e = element; e !is null; e = e.parent)
                    if (e is above)
                        return true;

                return false;
            }

            void put(Box box)
            {
                auto where = place();

                if (isWithin(where, box))
                    where = surface;

                where.children.insert(box, any(0, cast(int) where.children.length + 1));
            }

            string change()
            {
                immutable what = boxes.length < 6 ? 0 : any(0, 14);

                if (what == 0)
                {
                    if (boxes.length > 14)
                        return null;

                    auto box = new Box(numbers++);
                    box.width = any(4, 40);
                    box.height = any(4, 30);
                    box.margin = Thickness(any(-6, 50), any(-6, 40), 0, 0);
                    box.beyond = any(0, 3) == 0 ? any(1, 5) : 0;
                    put(box);
                    boxes ~= box;
                    return "add";
                }

                auto box = boxes[any(0, cast(int) boxes.length)];

                final switch (what)
                {
                    case 1, 2:
                        box.margin = Thickness(any(-6, 50), any(-6, 40), 0, 0);
                        return "move";
                    case 3:
                        box.width = any(1, 40);
                        return "width";
                    case 4:
                        box.height = any(1, 30);
                        return "height";
                    case 5:
                        box.visible = !box.visible;
                        return "visible";
                    case 6:
                        box.opacity = [0.0f, 0.5f, 1.0f][any(0, 3)];
                        return "opacity";
                    case 7:
                        box.clipToBounds = !box.clipToBounds;
                        return "clip";
                    case 8:
                        box.zIndex = any(-1, 2);
                        return "zIndex";
                    case 9, 10:
                        box.recolor(numbers++);
                        return "color";
                    case 11:
                        box.beyond = any(0, 5);
                        box.invalidateVisual();
                        return "beyond";
                    case 12:
                    {
                        // Away and back in one go, or for a while.
                        if (box.parent !is null)
                        {
                            (cast(TestContainer) box.parent).children.remove(box);
                            aside ~= box;
                        }

                        if (aside.length && any(0, 2))
                        {
                            auto back = aside[$ - 1];
                            aside = aside[0 .. $ - 1];
                            put(back);
                        }

                        return "take out";
                    }
                    case 13:
                    {
                        auto owner = place();
                        if (owner.children.length > 1)
                            owner.children.move(any(0, cast(int) owner.children.length),
                                                any(0, cast(int) owner.children.length));
                        return "order";
                    }
                }
            }

            string log;

            foreach (step; 0 .. 60)
            {
                log ~= text("\n", step, ":");

                foreach (i; 0 .. any(1, 4))
                {
                    log ~= " " ~ change();

                    // The system may ask for a part at any time.
                    if (any(0, 6) == 0)
                    {
                        surface.draw(Rect(any(0, 40), any(0, 30), any(1, 50), any(1, 40)));
                        log ~= " drawn";
                    }
                }

                surface.frame();
                assert(surface.isRight, text("seed ", seed, log));
                foreach (i; 0 .. 5)
                    assert(isFound(surface, Point(any(-5, across), any(-5, down))), text("seed ", seed, log));
            }
        }
    });
}

/// A scroll viewer with nothing of its own to be seen.
ScrollViewer plainViewer()
{
    static class Look
    {
        Template bare;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Look { bare: Template { target: ScrollViewer, ScrollPresenter { margin: @padding } } }`,
                "look.juice", __LINE__));
        }
    }

    auto viewer = new ScrollViewer;
    viewer.template_ = (new Look).bare;
    viewer.horizontalBar = ScrollBarMode.hidden;
    viewer.verticalBar = ScrollBarMode.hidden;
    viewer.horizontalAlignment = HorizontalAlignment.left;
    viewer.verticalAlignment = VerticalAlignment.top;
    return viewer;
}

unittest
{
    // Scrolled, with whatever else happens meanwhile: one scroll viewer in another, and
    // things in both that draw outside of their bounds.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import std.conv : text;

        foreach (seed; 0 .. 30)
        {
            auto random = Mt19937(seed);
            int any(int from, int to) { return uniform(from, to, random); }

            auto surface = new Surface;
            uint numbers = 1;
            Box[] boxes;

            Box boxIn(TestContainer where, int width, int height, int left, int top)
            {
                auto box = new Box(numbers++);
                box.width = width;
                box.height = height;
                box.margin = Thickness(left, top, 0, 0);
                where.children.add(box);
                boxes ~= box;
                return box;
            }

            ScrollViewer[2] viewers;
            TestContainer[2] sheets;

            foreach (i; 0 .. 2)
            {
                viewers[i] = plainViewer();
                viewers[i].width = i == 0 ? 70 : 30;
                viewers[i].height = i == 0 ? 50 : 24;
                viewers[i].margin = Thickness(any(0, 20), any(0, 20), 0, 0);
                sheets[i] = new TestContainer;
                viewers[i].content = sheets[i];

                foreach (k; 0 .. 8)
                    boxIn(sheets[i], any(4, 40), any(4, 30), any(-4, 120), any(-4, 160)).beyond = any(-3, 4) > 0 ? any(1, 5) : 0;
            }

            boxIn(surface, 60, 40, any(0, 30), any(0, 30));
            surface.children.add(viewers[0]);
            sheets[0].children.insert(viewers[1], 4);
            boxIn(surface, 12, 12, any(0, 80), any(0, 60)).opacity = 0.5f;

            string log;

            foreach (step; 0 .. 50)
            {
                log ~= text("\n", step, ":");

                foreach (k; 0 .. any(1, 4))
                {
                    auto viewer = viewers[any(0, 2)];
                    auto box = boxes[any(0, cast(int) boxes.length)];

                    final switch (any(0, 10))
                    {
                        case 0, 1, 2, 3:
                            viewer.offset = Point(any(0, 4) == 0 ? any(0, 90) : viewer.offset.x,
                                                  any(0, 150) + (any(0, 3) == 0 ? 0.4f : 0));
                            log ~= text(" offset ", viewer.offset);
                            break;
                        case 4:
                            viewer.padding = Thickness(any(0, 6));
                            log ~= " padding";
                            break;
                        case 5:
                            viewer.height = any(10, 60);
                            log ~= " height";
                            break;
                        case 6:
                            box.recolor(numbers++);
                            log ~= " color";
                            break;
                        case 7:
                            box.margin = Thickness(any(-4, 120), any(-4, 160), 0, 0);
                            log ~= " move";
                            break;
                        case 8:
                            box.visible = !box.visible;
                            log ~= " visible";
                            break;
                        case 9:
                            viewer.opacity = [0.5f, 1.0f][any(0, 2)];
                            log ~= " opacity";
                            break;
                    }
                }

                surface.frame();
                assert(surface.isRight, text("seed ", seed, log));
                foreach (i; 0 .. 5)
                    assert(isFound(surface, Point(any(-5, across), any(-5, down))), text("seed ", seed, log));
            }

            assert(viewers[0].extent.height > viewers[0].viewport.height, "there was something to scroll");
        }
    });
}

unittest
{
    // What is scrolled is drawn where the scroll viewer is, and nothing around it.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto surface = new Surface;
        auto beside = new Box(1);
        beside.width = 20;
        beside.height = 20;
        beside.margin = Thickness(60, 0, 0, 0);
        surface.children.add(beside);

        auto viewer = plainViewer();
        viewer.width = 40;
        viewer.height = 40;
        surface.children.add(viewer);

        auto sheet = new TestContainer;
        viewer.content = sheet;
        foreach (i; 0 .. 100)
        {
            auto row = new Box(10 + i);
            row.width = 30;
            row.height = 10;
            row.margin = Thickness(0, 10 * i, 0, 0);
            sheet.children.add(row);
        }

        surface.frame();
        assert(surface.isRight);

        surface.canvas.drawn = 0;
        viewer.offset = Point(0, 500);
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 4, "the rows that are seen");
    });
}

unittest
{
    // The mouse asks those it is over, and not every row there is.
    static class Row : Box
    {
        this(uint number) { super(number); }

        static int asked;

        override bool containsPoint(Point point)
        {
            ++asked;
            return super.containsPoint(point);
        }
    }

    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto surface = new Surface;
        Row[] rows;
        foreach (i; 0 .. 100)
        {
            auto row = new Row(i + 1);
            row.width = 30;
            row.height = 10;
            row.margin = Thickness(0, 10 * i, 0, 0);
            surface.children.add(row);
            rows ~= row;
        }

        surface.frame();
        assert(surface.hitTest(Point(5, 25)) is rows[2]);
        assert(Row.asked == 1);

        // One that goes there is found there after the next layout, and one that is out of
        // the way without any.
        rows[90].margin = Thickness(0, 25, 0, 0);
        assert(surface.hitTest(Point(5, 25)) is rows[2]);
        surface.frame();
        assert(surface.hitTest(Point(5, 25)) is rows[90]);
        rows[90].opacity = 0;
        assert(surface.hitTest(Point(5, 25)) is rows[2]);
        rows[90].opacity = 1;
        assert(surface.hitTest(Point(5, 25)) is rows[90]);
    });
}

unittest
{
    // And little is drawn for a little change.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto surface = new Surface;
        Box[] boxes;

        foreach (i; 0 .. 12)
        {
            auto box = new Box(i + 1);
            box.width = 10;
            box.height = 10;
            box.margin = Thickness(12 * (i % 4), 12 * (i / 4), 0, 0);

            auto inner = new Box(100 + i);
            inner.width = 4;
            inner.height = 4;
            box.children.add(inner);

            surface.children.add(box);
            boxes ~= box;
        }

        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn >= 24);

        surface.canvas.drawn = 0;
        surface.frame();
        assert(surface.canvas.drawn == 0, "nothing has changed");

        boxes[5].recolor(500);
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 2, "the box and what is in it");

        // Two far apart do not bring in what lies between them.
        surface.canvas.drawn = 0;
        boxes[0].recolor(501);
        boxes[11].recolor(502);
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 4);

        // The inner one covers no more than itself, and the one around it has to
        // be drawn under it.
        surface.canvas.drawn = 0;
        auto inner = cast(Box) boxes[3].children[0];
        inner.recolor(503);
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 2);

        // Where it sticks out there is nothing else to draw.
        inner.margin = Thickness(12, 0, -20, 0);
        surface.frame();
        surface.canvas.drawn = 0;
        inner.recolor(504);
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 1);
    });
}

unittest
{
    // Drawn by request of the system between two changes, with no layout to see what
    // was on the screen in the meantime.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto surface = new Surface;
        auto box = new Box(1);
        box.width = 20;
        box.height = 20;
        box.opacity = 0;
        surface.children.add(box);
        surface.frame();

        box.opacity = 1;
        surface.draw(Rect(0, 0, across, down));
        box.opacity = 0;
        surface.frame();
        assert(surface.isRight);
        assert(surface.canvas.drawn == 1, "in the meantime");
    });
}

unittest
{
    // Real controls in the look of the theme, with the mouse and the keyboard at them.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.platform.window : Key, ModifierKeys, MouseButton;
        import cherry.ui.controls;
        import cherry.ui.testing : makeWindow;
        import cherry.ui.theme : Theme, ThemeMode;
        import cherry.ui.themes.fluent : FluentTheme;
        import std.conv : text;

        enum width = 260, height = 150;

        Theme.current = new FluentTheme;
        scope (exit)
        {
            Theme.current = null;
            Theme.mode = ThemeMode.system;
        }

        foreach (seed; 0 .. 12)
        {
            auto random = Mt19937(seed);
            int any(int from, int to) { return uniform(from, to, random); }

            auto w = makeWindow();
            w.window.width = width;
            w.window.height = height;

            ToggleButton[] buttons;
            StackPanel[3] columns;
            auto all = new StackPanel;
            all.orientation = Orientation.horizontal;
            all.margin = Thickness(4);
            w.window.content = all;

            foreach (i, ref column; columns)
            {
                column = new StackPanel;
                column.margin = Thickness(4, 0, 4, 0);
                all.children.add(column);

                foreach (k; 0 .. 4)
                {
                    ToggleButton button = i == 0 ? new CheckBox : i == 1 ? new RadioButton : new ToggleButton;
                    button.content = ["One", "Two", "Three", "Four"][k];
                    column.children.add(button);
                    buttons ~= button;
                }
            }

            auto canvas = new Canvas(width, height);
            auto host = w.platform.host;
            host.onFocusChanged(true);

            void frame()
            {
                w.window.updateLayout();

                Region waiting;
                foreach (part; w.platform.invalidatedRegions)
                    waiting.add(part.empty ? Rect(0, 0, width, height) : part);
                w.platform.invalidatedRegions = null;

                foreach (part; waiting.rects)
                {
                    canvas.pushClip(part.whole);
                    canvas.clear(Color.white);
                    w.window.renderSubtree(canvas, part.whole);
                    canvas.popClip();
                }
            }

            bool isRight()
            {
                auto whole = new Canvas(width, height);
                w.window.renderSubtree(whole);
                return whole.pixels == canvas.pixels;
            }

            // Brushes that are changed while something is painted with them, one of them
            // all letters of a column and one the frame around whoever has the keyboard.
            SolidColorBrush[3] brushes;
            foreach (ref brush; brushes)
                brush = new SolidColorBrush(Color.white);
            columns[1].setValue(TextBlock.foregroundProperty, Value(brushes[0]));
            foreach (button; buttons)
                button.focusPen = new Pen(brushes[1], 2);

            string log;
            int x, y, partly;
            bool isDown;

            string change()
            {
                auto button = buttons[any(0, cast(int) $)];

                final switch (any(0, 18))
                {
                    case 0, 1, 2:
                        x = any(0, width);
                        y = any(0, height);
                        host.onMouseMove(x, y);
                        return text("mouse ", x, ",", y);
                    case 3, 4:
                        isDown = !isDown;
                        if (isDown)
                            host.onMouseDown(MouseButton.left, x, y);
                        else
                            host.onMouseUp(MouseButton.left, x, y);
                        return isDown ? "down" : "up";
                    case 5:
                        host.onMouseLeave();
                        return "leave";
                    case 6, 7, 8:
                    {
                        immutable key = [Key.tab, Key.tab, Key.down, Key.up, Key.space, Key.enter][any(0, 6)];
                        host.onKeyDown(key, any(0, 4) ? ModifierKeys.none : ModifierKeys.shift, false);
                        if (any(0, 3))
                            host.onKeyUp(key, ModifierKeys.none);
                        return text(key);
                    }
                    case 9:
                        button.checked = !button.checked;
                        return "checked";
                    case 10:
                        if (auto box = cast(CheckBox) button)
                            box.mixed = !box.mixed;
                        return "mixed";
                    case 11:
                        button.enabled = !button.enabled;
                        return "enabled";
                    case 12:
                        if (any(0, 3) == 0)
                            button.content = null;
                        else
                            button.content = ["One", "Another one", "A"][any(0, 3)];
                        return "content";
                    case 13:
                        if (any(0, 4) == 0)
                            Theme.mode = any(0, 2) ? ThemeMode.dark : ThemeMode.light;
                        else
                            button.visible = !button.visible;
                        return "theme or visible";
                    case 14, 15:
                    {
                        auto brush = brushes[any(0, 3)];
                        if (!brush.isFrozen)
                            brush.color = Color.rgb(any(0, 2), any(0, 2), any(0, 2));
                        return "color";
                    }
                    case 16:
                        if (any(0, 3) == 0)
                            button.clearValue(Control.backgroundProperty);
                        else
                            button.background = brushes[any(0, 3)];
                        return "brush";
                    case 17:
                        // The last one may be frozen at any time, and there is another one then.
                        if (!brushes[2].isFrozen && any(0, 2))
                            brushes[2].color = Color.rgb(0.5, 0.5, any(0, 2));
                        brushes[2].freeze();
                        if (any(0, 2))
                            brushes[2] = new SolidColorBrush(Color.white);
                        return "freeze";
                }
            }

            foreach (step; 0 .. 80)
            {
                log ~= text("\n", step, ":");
                foreach (i; 0 .. any(1, 4))
                    log ~= " " ~ change();

                canvas.drawn = 0;
                frame();
                partly += canvas.drawn > 0 && canvas.drawn < 20;
                assert(isRight, text("seed ", seed, log));
                foreach (i; 0 .. 5)
                    assert(isFound(w.window, Point(any(0, width), any(0, height))), text("seed ", seed, log));
            }

            assert(partly > 20, "most of it was not drawn, most of the time");
        }
    });
}

/// Something whose size goes by the pen it is drawn with.
class Framed : TestContainer
{
    shared static this()
    {
        PropertyMetadata meta;
        meta.defaultValue = Value(cast(Pen) null);
        meta.affectsMeasure = true;
        meta.affectsRender = true;
        frameProperty = Property.register("frame", getRtti!Pen(), getRtti!Framed(), meta);
    }

    static immutable(Property) frameProperty;

    @property Pen frame() const { return getValue(frameProperty).get!Pen; }
    @property void frame(Pen value) { setValue(frameProperty, Value(value)); }

    /// Something to be done once, in the middle of a layout.
    void delegate() whileMeasured, whileAsked;

    protected override Size measureOverride(Size available)
    {
        once(whileMeasured);

        immutable thickness = frame is null ? 0 : frame.thickness;
        return Size(2 * thickness, 2 * thickness);
    }

    override @property Rect renderBounds()
    {
        once(whileAsked);
        return super.renderBounds;
    }

    private static void once(ref void delegate() what)
    {
        auto now = what;
        what = null;
        if (now !is null)
            now();
    }
}

/// A window with a few rows of ten, one below the other, and what was asked of it.
struct Rows
{
    import cherry.ui.controls : Border, StackPanel;
    import cherry.ui.testing : makeWindow, TestWindow;

    TestWindow window;
    StackPanel panel;
    Border[]   rows;

    static Rows make(int count)
    {
        auto made = Rows(makeWindow(), new StackPanel);
        made.window.window.content = made.panel;

        foreach (i; 0 .. count)
        {
            auto row = new Border;
            row.height = 10;
            made.panel.children.add(row);
            made.rows ~= row;
        }

        made.settle();
        return made;
    }

    void settle()
    {
        window.window.updateLayout();
        window.platform.invalidatedRegions = null;
    }

    /// Which rows are drawn again once there has been a layout.
    int[] drawn()
    {
        window.window.updateLayout();
        scope (exit) window.platform.invalidatedRegions = null;

        int[] numbers;
        foreach (i; 0 .. cast(int) rows.length)
            foreach (part; window.platform.invalidatedRegions)
                if (!part.intersect(Rect(0, 10 * i, 1, 10)).empty)
                {
                    numbers ~= i;
                    break;
                }

        return numbers;
    }
}

unittest
{
    // What is painted with a brush is drawn again when that brush changes, whatever it is
    // that changes about it.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.ui.controls : Border;

        auto r = Rows.make(6);
        bool isPending() { return LayoutManager.forCurrentThread().isPassPending; }

        auto flat = new SolidColorBrush(Color.white);
        flat.color = Color.black;
        assert(!isPending, "nobody is painted with it");

        r.rows[1].background = flat;
        r.rows[4].borderBrush = flat;
        assert(r.drawn == [1, 4]);

        flat.color = Color.white;
        assert(isPending);
        flat.color = Color.black;
        assert(r.drawn == [1, 4]);
        assert(r.drawn is null && !isPending);
        flat.color = Color.black;
        assert(!isPending, "it was that already");

        auto ramp = new LinearGradientBrush(Color.black, Color.white);
        r.rows[2].background = ramp;
        r.settle();
        ramp.end = Point(1, 1);
        assert(r.drawn == [2]);
        ramp.stops = null;
        assert(r.drawn == [2]);

        // One and the same change may be seen in several windows.
        auto other = Rows.make(3);
        other.rows[0].background = flat;
        other.settle();
        flat.color = Color.white;
        assert(other.drawn == [0]);
        r.window.window.updateLayout();
        assert(r.drawn == [1, 4], "one layout is for all of them");

        other.window.window.close();
        other.window.platform.invalidatedRegions = null;
        flat.color = Color.black;
        assert(r.drawn == [1, 4] && other.window.platform.invalidatedRegions is null);

        // It is the brush that is there now that counts.
        r.rows[1].background = new SolidColorBrush(Color.white);
        r.rows[4].clearValue(Border.borderBrushProperty);
        r.settle();
        flat.color = Color.white;
        assert(r.drawn is null);

        // To freeze it changes nothing, and does not hide what has changed before.
        ramp.end = Point(0, 1);
        ramp.freeze();
        assert(r.drawn == [2]);
        flat.color = Color.black;
        assert(r.drawn is null);
    });
}

unittest
{
    // The same for a pen and the brush in it, and for what comes down the tree.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.ui.controls : TextBlock;

        auto r = Rows.make(4);
        auto framed = new Framed;
        r.rows[1].child = framed;

        auto ink = new SolidColorBrush(Color.black);
        auto pen = new Pen(ink, 1);
        framed.frame = pen;
        r.settle();
        assert(framed.desiredSize == Size(2, 2));

        ink.color = Color.white;
        assert(r.drawn == [1]);
        pen.thickness = 3;
        assert(r.drawn == [1]);
        assert(framed.desiredSize == Size(6, 6), "and laid out again where the size goes by it");

        auto next = new SolidColorBrush(Color.black);
        pen.brush = next;
        assert(r.drawn == [1]);
        ink.color = Color.black;
        assert(r.drawn is null);
        next.color = Color.white;
        assert(r.drawn == [1]);

        auto letters = new SolidColorBrush(Color.black);
        r.rows[3].setValue(TextBlock.foregroundProperty, Value(letters));
        auto text = new TextBlock;
        text.text = "text";
        r.rows[3].child = text;
        r.settle();
        letters.color = Color.white;
        assert(r.drawn == [3]);
    });
}

unittest
{
    // It does not matter when and where the brush has come to the element.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import cherry.ui.controls : Border;

        auto r = Rows.make(3);
        auto brush = new SolidColorBrush(Color.white);

        // Deep down in something that is put into the window later.
        auto outer = new Border, middle = new Border, inner = new Border;
        inner.background = brush;
        middle.child = inner;
        outer.child = middle;
        r.rows[1].child = outer;
        r.settle();
        brush.color = Color.black;
        assert(r.drawn == [1]);

        // Out of the window there is nothing to draw, and back in it all is as before.
        r.rows[1].child = null;
        r.settle();
        brush.color = Color.white;
        assert(r.drawn is null);
        r.rows[2].child = outer;
        assert(r.drawn == [2]);
        brush.color = Color.black;
        assert(r.drawn == [2]);

        // And where there was nothing of the kind for a while.
        inner.background = null;
        brush.color = Color.white;
        r.settle();
        inner.background = brush;
        r.settle();
        brush.color = Color.black;
        assert(r.drawn == [2]);
    });
}

unittest
{
    // A brush may be changed in the middle of a layout as well.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto r = Rows.make(3);
        auto brush = new SolidColorBrush(Color.white);
        auto framed = new Framed;
        r.rows[0].child = framed;
        r.rows[2].background = brush;
        r.settle();

        framed.whileMeasured = { brush.color = Color.black; };
        framed.invalidateMeasure();
        assert(r.drawn == [2]);

        // By the time an element says how far it draws the others have been asked already,
        // so that is for the next one.
        framed.whileAsked = { brush.color = Color.white; };
        framed.invalidateVisual();
        r.settle();
        assert(framed.whileAsked is null);
        assert(LayoutManager.forCurrentThread().isPassPending);
        assert(r.drawn == [2]);
        assert(!LayoutManager.forCurrentThread().isPassPending);
    });
}

unittest
{
    // A brush keeps nobody in memory who was painted with it, and nor does the window.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        import core.memory : GC;
        import cherry.ui.controls : Border;

        static size_t s_gone;
        static class Passing : Border
        {
            ~this() { ++s_gone; }
        }

        static void pass(ref Rows r, SolidColorBrush brush, Color color)
        {
            foreach (i; 0 .. 50)
            {
                auto passing = new Passing;
                passing.background = brush;
                r.panel.children.add(passing);
            }

            r.settle();
            brush.color = color;
            r.settle();
            r.panel.children.clear();
            r.settle();
        }

        auto r = Rows.make(0);
        auto brush = new SolidColorBrush(Color.white);
        foreach (i; 0 .. 4)
            pass(r, brush, i % 2 ? Color.white : Color.black);

        // A pointer left behind on the stack can still hold one round of them, but not all
        // four.
        GC.collect();
        assert(s_gone >= 100);
    });
}

/// Something plain that brushes go by.
class Paints
{
    mixin Bindable!(Color, "tint",
                    Point, "end");
}

/// Markup in which brushes follow something else, each in another place.
class Painted : StackPanel
{
    Border    flat, ramp, spot;
    TextBlock letters;
    Framed    framed;
    Paints    paints;

    this(Paints paints)
    {
        this.paints = paints;

        mixin(JuiceCompiler.loadFromText(q{Painted {
            Border => flat { height: 10, background: SolidColorBrush { color: @{ paints.tint } } },
            Border => ramp { height: 10, background: LinearGradientBrush { end: @{ paints.end } } },
            Border {
                height: 10,
                TextBlock.foreground: SolidColorBrush { color: @{ paints.tint } },
                TextBlock => letters { text: "text" }
            },
            Framed => framed { height: 10, frame: Pen { brush: SolidColorBrush { color: @{ paints.tint } } } },
            Border { height: 10, background: "#123456" },
            Border => spot {
                height: 10,
                background: RadialGradientBrush {
                    center: @{ paints.end }, radius: 0.75, stops: ["#ffffff 0.1", "#000000 1"]
                }
            }
        }}, "painted.juice", __LINE__));
    }
}

unittest
{
    // A brush in markup that follows something else takes the picture along.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        auto r = Rows.make(0);
        auto paints = new Paints;
        paints.tint = Color.white;
        auto painted = new Painted(paints);
        r.window.window.content = painted;
        r.rows.length = 6;
        r.settle();
        assert(r.drawn is null);

        paints.tint = Color.black;
        assert(r.drawn == [0, 2, 3]);
        assert((cast(SolidColorBrush) painted.flat.background).color == Color.black);
        paints.tint = Color.black;
        assert(r.drawn is null);

        paints.end = Point(1, 1);
        assert(r.drawn == [1, 5]);

        auto spot = cast(RadialGradientBrush) painted.spot.background;
        assert(spot.center == Point(1, 1) && spot.radius == 0.75f);
        assert(spot.stops == [GradientStop(0.1, Color.white), GradientStop(1, Color.black)]);

        // One that is replaced by a brush from elsewhere does so no longer.
        painted.flat.background = new SolidColorBrush(Color.white);
        r.settle();
        paints.tint = Color.white;
        assert(r.drawn == [2, 3]);
    });
}

unittest
{
    // Every thread looks after the windows of its own, all of them at the same time.
    import core.thread : Thread;
    import cherry.core.threading.testing : releaseAmbientDispatcher;

    auto frozen = new SolidColorBrush(Color.white);
    frozen.freeze();

    static void show(SolidColorBrush frozen)
    {
        // Of the thread, and gone with it.
        scope (exit) releaseAmbientDispatcher();

        auto r = Rows.make(4);
        auto brush = new SolidColorBrush(Color.white);
        auto pen = new Pen(frozen, 1);
        auto framed = new Framed;
        framed.frame = pen;
        r.rows[0].background = frozen;
        r.rows[1].background = brush;
        r.rows[3].child = framed;
        r.settle();

        foreach (i; 0 .. 200)
        {
            brush.color = i % 2 ? Color.white : Color.black;
            assert(r.drawn == [1]);
            pen.thickness = 1 + i % 2;
            assert(r.drawn == (i ? [3] : null), "the first one is what it was");
            assert(r.drawn is null, "whatever the others are doing");
        }
    }

    Thread[] threads;
    foreach (i; 0 .. 3)
        threads ~= new Thread({ show(frozen); });
    foreach (thread; threads)
        thread.start();
    foreach (thread; threads)
        thread.join();
}
