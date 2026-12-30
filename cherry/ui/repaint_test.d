module cherry.ui.repaint_test;

/*
 * The one thing that must hold however little of a window is drawn: the picture is
 * the one that drawing all of it would have given.
 */

version (unittest):

import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.threading : Dispatcher;
import cherry.core.threading.testing : withDispatcher;
import cherry.platform.eventloop : ManualEventLoop;
import cherry.platform.render;
import cherry.ui.controls.scrollpresenter : ScrollPresenter;
import cherry.ui.controls.scrollviewer : ScrollBarMode, ScrollViewer;
import cherry.ui.element : Element, HorizontalAlignment, TestContainer, VerticalAlignment;
import cherry.ui.templates : Template;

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
    uint[across * down] pixels;

    /// How many times something was drawn.
    int drawn;

    void clear(Color color)
    {
        paint(Rect(0, 0, across, down), 0, true);
    }

    void fillRectangle(Rect rect, Paint paint)
    {
        ++drawn;
        this.paint(placed(rect), (cast(Mark) paint).number, false);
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

    void drawRectangle(Rect rect, Stroke stroke) { assert(false); }
    void fillRoundedRectangle(Rect rect, float x, float y, Paint paint) { assert(false); }
    void drawRoundedRectangle(Rect rect, float x, float y, Stroke stroke) { assert(false); }
    void fillEllipse(Rect bounds, Paint paint) { assert(false); }
    void fillPolygon(const(Point)[] points, Paint paint) { assert(false); }
    void drawEllipse(Rect bounds, Stroke stroke) { assert(false); }
    void drawLine(Point from, Point to, Stroke stroke) { assert(false); }
    void drawText(TextLayout layout, Point origin, Paint paint) { assert(false); }

private:
    /// Nothing here is ever scaled or turned.
    Rect placed(Rect rect)
    {
        immutable corner = currentTransform.transform(Point(rect.x, rect.y));
        return Rect(corner.x, corner.y, rect.width, rect.height);
    }

    @property Rect clip()
    {
        return _clips.length ? _clips[$ - 1] : Rect(0, 0, across, down);
    }

    void paint(Rect area, uint number, bool afresh)
    {
        area = area.intersect(clip);

        foreach (fade; _fades)
            number = number * 31 + fade;

        foreach (y; cast(int) area.y .. cast(int) area.bottom)
            foreach (ref pixel; pixels[y * across + cast(int) area.x .. y * across + cast(int) area.right])
                pixel = afresh ? 0 : pixel * 16_777_619 + number;
    }

    Matrix[] _transforms;
    Rect[]   _clips;
    uint[]   _fades;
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
