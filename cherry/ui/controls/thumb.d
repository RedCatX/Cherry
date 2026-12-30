module cherry.ui.controls.thumb;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.multicast : event;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform.render : Point;
import cherry.ui.controls.control;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

/**
 * Something to take hold of with the mouse and drag: the thumb of a scroll bar or
 * of a slider, the line between two columns.
 *
 * It does not move by itself.  It says how far it has been dragged, and whoever
 * listens decides what comes of that.
 *
 * **The distance is counted from where the drag began**, and not from the last time
 * it was told.  So what is dragged is set to what it was then and the distance on
 * top, however many of the events there were in between and whether or not the
 * layout has caught up with them; and dragged past a limit and back, it is under
 * the pointer again as soon as the pointer is.
 * ---
 * line.onDragStarted ~= (Element sender, RoutedEventArgs args) {
 *     former = column.width;
 * };
 * line.onDrag ~= (Element sender, RoutedEventArgs args) {
 *     column.width = former + (cast(ThumbDragEventArgs) args).distanceX;
 * };
 * ---
 *
 * The keyboard has nothing to drag with, so a Tab does not stop here.
 */
class Thumb : Control
{
    shared static this()
    {
        PropertyMetadata draggingMeta;
        draggingMeta.defaultValue = Value(false);

        isDraggingKey = Property.registerReadOnly("isDragging",
            getRtti!bool(), getRtti!Thumb(), draggingMeta);

        PropertyMetadata focusableMeta;
        focusableMeta.defaultValue = Value(false);
        focusableProperty.overrideMetadata(getRtti!Thumb(), focusableMeta);

        dragStartedEvent = RoutedEvent.register("onDragStarted", RoutingStrategy.bubble, getRtti!Thumb());
        dragEvent        = RoutedEvent.register("onDrag", RoutingStrategy.bubble, getRtti!Thumb());
        dragEndedEvent   = RoutedEvent.register("onDragEnded", RoutingStrategy.bubble, getRtti!Thumb());
    }

    static immutable(RoutedEvent) dragStartedEvent;
    static immutable(RoutedEvent) dragEvent;
    static immutable(RoutedEvent) dragEndedEvent;

    /// Whether it is being dragged, which begins with the press.
    static @property immutable(Property) isDraggingProperty() pure nothrow
    {
        return isDraggingKey.property;
    }

    /// ditto
    @property bool isDragging() const
    {
        return getValue(isDraggingProperty).get!bool;
    }

   /**
    * Raised when the thumb is taken hold of, each time the pointer has gone
    * somewhere else with it, and when it is let go of.
    *
    * The arguments are ThumbDragEventArgs.  The events bubble, so what a thumb is a
    * part of hears them without looking for it.
    */
    @event @property auto onDragStarted()
    {
        return routedAccessor(this, dragStartedEvent);
    }

    /// ditto
    @event @property auto onDrag()
    {
        return routedAccessor(this, dragEvent);
    }

    /// ditto
    @event @property auto onDragEnded()
    {
        return routedAccessor(this, dragEndedEvent);
    }

    /// Lets go of the mouse and ends the drag as one that was not meant.
    void cancelDrag()
    {
        finish(true);
    }

protected:
    override void handleMouseDown(RoutedEventArgs args)
    {
        super.handleMouseDown(args);

        auto mouse = cast(MouseEventArgs) args;
        if (mouse is null || mouse.button != MouseButton.left)
            return;

        // Not also a press on what is under the thumb.
        args.handled = true;

        if (!isEnabled || isDragging)
            return;

        // Without the mouse nobody would say where it goes from here, nor when it
        // is let go.
        captureMouse();
        if (!isMouseCaptured)
            return;

        _start = Point(mouse.x, mouse.y);
        _distance = Point.init;

        // The release of a press that failed may never get here.
        scope (failure) finish(true);

        setValue(isDraggingKey, Value(true));
        raise(dragStartedEvent);
    }

    override void handleMouseMove(RoutedEventArgs args)
    {
        super.handleMouseMove(args);

        if (isDragging)
            follow(cast(MouseEventArgs) args);
    }

    override void handleMouseUp(RoutedEventArgs args)
    {
        super.handleMouseUp(args);

        auto mouse = cast(MouseEventArgs) args;
        if (mouse is null || mouse.button != MouseButton.left)
            return;

        args.handled = true;

        if (isDragging)
        {
            scope (exit) finish(false);
            follow(mouse);
        }
    }

    override void handleMouseCaptureLost(RoutedEventArgs args)
    {
        super.handleMouseCaptureLost(args);

        // A menu, another window, or the thumb itself is gone or disabled.
        if (args.originalSource is this)
            finish(true);
    }

private:
    void follow(MouseEventArgs mouse)
    {
        if (mouse is null)
            return;

        // In the space of the window.  Nothing in the tree is scaled or turned, so
        // it is as far in every other, and this one does not move with the thumb.
        immutable distance = Point(mouse.x - _start.x, mouse.y - _start.y);
        if (distance == _distance)
            return;

        _distance = distance;
        raise(dragEvent);
    }

    void finish(bool isCanceled)
    {
        if (!isDragging)
            return;

        // First, because giving the mouse back comes round to here again.
        setValue(isDraggingKey, Value(false));
        releaseMouseCapture();
        raise(dragEndedEvent, isCanceled);
    }

    void raise(immutable(RoutedEvent) routedEvent, bool isCanceled = false)
    {
        raiseEvent(new ThumbDragEventArgs(routedEvent, _distance.x, _distance.y, isCanceled));
    }

    static immutable(ReadOnlyPropertyKey) isDraggingKey;

    Point _start;
    Point _distance;
}

/// How far a Thumb is from where it was taken hold of.
class ThumbDragEventArgs : RoutedEventArgs
{
    this(immutable(RoutedEvent) routedEvent, float distanceX, float distanceY,
         bool isCanceled = false)
    {
        super(routedEvent);
        _distanceX = distanceX;
        _distanceY = distanceY;
        _isCanceled = isCanceled;
    }

    /// To the right of where the drag began, or to the left if it is negative.
    @property float distanceX() pure const nothrow
    {
        return _distanceX;
    }

    /// Below where it began, or above if it is negative.
    @property float distanceY() pure const nothrow
    {
        return _distanceY;
    }

   /**
    * Whether the drag has ended without the button being let go: something else took
    * the mouse, or it was called off.  Only ever true in onDragEnded.
    */
    @property bool isCanceled() pure const nothrow
    {
        return _isCanceled;
    }

private:
    float _distanceX;
    float _distanceY;
    bool  _isCanceled;
}

version (unittest)
{
    import cherry.platform.render : Thickness;
    import cherry.platform.window : PlatformWindowHost;
    import cherry.ui.testing : makeWindow, TestWindow;

    /// A window with a thumb of 20 by 20 at (100, 50), and what it says.
    private struct Bench
    {
        TestWindow window;
        TestContainer host;
        Thumb thumb;
        string[]* log;

        @property PlatformWindowHost input() { return window.platform.host; }

        string[] take()
        {
            auto all = *log;
            *log = null;
            return all;
        }
    }

    private Bench bench()
    {
        import std.format : format;

        auto b = Bench(makeWindow(), new TestContainer, new Thumb, (new string[][](1)).ptr);

        b.thumb.width = 20;
        b.thumb.height = 20;
        b.thumb.margin = Thickness(100, 50, 0, 0);
        b.thumb.horizontalAlignment = HorizontalAlignment.left;
        b.thumb.verticalAlignment = VerticalAlignment.top;
        b.host.children.add(b.thumb);
        b.window.window.content = b.host;
        b.window.window.updateLayout();

        // Heard further up, where a scroll bar would be.
        auto log = b.log;
        foreach (what; [Thumb.dragStartedEvent, Thumb.dragEvent, Thumb.dragEndedEvent])
            b.host.addEventHandler(what, (Element sender, RoutedEventArgs args) {
                auto drag = cast(ThumbDragEventArgs) args;
                *log ~= format("%s %s,%s%s", args.routedEvent.name, drag.distanceX, drag.distanceY,
                               drag.isCanceled ? " canceled" : "");
            });

        return b;
    }
}

unittest
{
    // Taken, dragged, let go.  The distance is the one from the start.
    auto b = bench();
    assert(!b.thumb.focusable);

    b.input.onMouseMove(110, 60);
    assert(b.take() == []);

    b.input.onMouseDown(MouseButton.left, 110, 60);
    assert(b.thumb.isDragging && b.window.platform.mouseCaptured);
    assert(b.take() == ["onDragStarted 0,0"]);

    b.input.onMouseMove(113, 60);
    b.input.onMouseMove(113, 65);
    b.input.onMouseMove(113, 65);
    assert(b.take() == ["onDrag 3,0", "onDrag 3,5"], "and nothing for a move to the same place");

    // Far away from it, and the thumb itself somewhere else by now.
    b.thumb.margin = Thickness(10, 10, 0, 0);
    b.window.window.updateLayout();
    b.input.onMouseMove(-90, 460);
    assert(b.take() == ["onDrag -200,400"]);

    // Let go somewhere it was not seen before.
    b.input.onMouseUp(MouseButton.left, 111, 61);
    assert(b.take() == ["onDrag 1,1", "onDragEnded 1,1"]);
    assert(!b.thumb.isDragging && !b.window.platform.mouseCaptured);

    b.input.onMouseMove(120, 80);
    b.input.onMouseUp(MouseButton.left, 120, 80);
    assert(b.take() == []);

    // The next one starts from nothing.
    b.input.onMouseMove(15, 15);
    b.input.onMouseDown(MouseButton.left, 15, 15);
    b.input.onMouseUp(MouseButton.left, 15, 15);
    assert(b.take() == ["onDragStarted 0,0", "onDragEnded 0,0"]);
}

unittest
{
    // Only with the left button, and only by the thumb.
    auto b = bench();

    b.input.onMouseMove(110, 60);
    b.input.onMouseDown(MouseButton.right, 110, 60);
    assert(!b.thumb.isDragging);
    b.input.onMouseUp(MouseButton.right, 110, 60);

    b.input.onMouseDown(MouseButton.left, 110, 60);
    b.input.onMouseUp(MouseButton.right, 110, 60);
    assert(b.thumb.isDragging, "another button does not end it");
    b.input.onMouseUp(MouseButton.left, 110, 60);
    b.take();

    b.input.onMouseMove(50, 20);
    b.input.onMouseDown(MouseButton.left, 50, 20);
    b.input.onMouseMove(110, 60);
    b.input.onMouseUp(MouseButton.left, 110, 60);

    b.thumb.enabled = false;
    b.input.onMouseDown(MouseButton.left, 110, 60);
    b.input.onMouseUp(MouseButton.left, 110, 60);
    assert(b.take() == []);
}

unittest
{
    // A press on the thumb is not one on what it lies on.
    auto b = bench();
    int below;
    b.host.onMouseDown ~= (Element sender, RoutedEventArgs args) { ++below; };
    b.host.onMouseUp ~= (Element sender, RoutedEventArgs args) { ++below; };

    b.input.onMouseMove(110, 60);
    b.input.onMouseDown(MouseButton.left, 110, 60);
    b.input.onMouseUp(MouseButton.left, 110, 60);
    assert(below == 0);
}

unittest
{
    // What ends a drag but the button.
    auto b = bench();

    void start()
    {
        b.input.onMouseMove(110, 60);
        b.input.onMouseDown(MouseButton.left, 110, 60);
        b.input.onMouseMove(110, 70);
        assert(b.thumb.isDragging);
        b.take();
    }

    start();
    b.thumb.cancelDrag();
    assert(!b.thumb.isDragging && !b.window.platform.mouseCaptured);
    assert(b.take() == ["onDragEnded 0,10 canceled"]);
    b.input.onMouseUp(MouseButton.left, 110, 70);
    b.thumb.cancelDrag();
    assert(b.take() == []);

    // The system takes the mouse.
    start();
    b.input.onMouseCaptureLost();
    assert(!b.thumb.isDragging && b.take() == ["onDragEnded 0,10 canceled"]);
    b.input.onMouseUp(MouseButton.left, 110, 70);

    start();
    b.thumb.enabled = false;
    assert(!b.thumb.isDragging && b.take() == ["onDragEnded 0,10 canceled"]);
    b.input.onMouseUp(MouseButton.left, 110, 70);
    b.thumb.enabled = true;

    // Gone from the tree, where nobody above hears of it any more.
    start();
    b.host.children.remove(b.thumb);
    assert(!b.thumb.isDragging && !b.window.platform.mouseCaptured);
}

unittest
{
    // A handler may end the drag it is told of, or fail at it.
    import std.exception : assertThrown;

    auto b = bench();
    RoutedEventHandler stop = (Element sender, RoutedEventArgs args) { b.thumb.cancelDrag(); };

    b.thumb.onDragStarted ~= stop;
    b.input.onMouseMove(110, 60);
    b.input.onMouseDown(MouseButton.left, 110, 60);
    assert(!b.thumb.isDragging && !b.window.platform.mouseCaptured);
    b.input.onMouseUp(MouseButton.left, 110, 60);
    b.thumb.onDragStarted -= stop;
    b.take();

    b.thumb.onDragStarted ~= (Element sender, RoutedEventArgs args) { throw new Exception("no"); };
    assertThrown(b.input.onMouseDown(MouseButton.left, 110, 60));
    assert(!b.thumb.isDragging && !b.window.platform.mouseCaptured);
}
