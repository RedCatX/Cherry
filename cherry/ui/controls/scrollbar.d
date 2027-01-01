module cherry.ui.controls.scrollbar;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.multicast : event;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.buttonbase;
import cherry.ui.controls.rangebase;
import cherry.ui.controls.stackpanel : Orientation;
import cherry.ui.controls.thumb;
import cherry.ui.controls.track;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.media.brush : Brush;
import cherry.ui.palette : like;

/**
 * A scroll bar.  Its value is how far something has been scrolled, and the range is
 * how far it can be.
 *
 * **It asks, and somebody else may decide.**  When the user does something with it, it
 * raises onScroll with the value that would come of that, and takes it itself only if
 * nobody has handled the event.  So on its own it works like any other control, and
 * whoever scrolls something with it handles the event, does the scrolling, and has the
 * value follow by a binding.  A value that is bound one way is never taken by itself; see
 * CherryObject.offerValue.
 *
 * **What it looks like is up to its template**, and so is which of its parts there are.
 * The theme has one, and without any there is nothing to see.  It goes by the names of
 * the parts and does without the ones that are missing:
 *
 *   - `track`, a Track, with the thumb that is dragged;
 *   - `back` and `forward`, the arrows, which go a `step`;
 *   - `pageBack` and `pageForward`, the buttons before and after the thumb, which go as
 *     far as is seen at once.
 *
 * ---
 * Template {
 *     target: ScrollBar,
 *
 *     Track => track {
 *         orientation: @orientation,
 *         minimum: @minimum,
 *         maximum: @maximum,
 *         value: @value,
 *         viewport: @viewport,
 *
 *         before: RepeatButton => pageBack { focusable: false },
 *         thumb: Thumb { minHeight: 30 },
 *         after: RepeatButton => pageForward { focusable: false }
 *     }
 * }
 * ---
 *
 * The buttons are any that click, and those that repeat go on while they are held.
 * They had better not take the keyboard: scrolling a text is no reason to stop typing
 * in it.  Neither does the scroll bar, so a Tab does not stop here.
 */
class ScrollBar : RangeBase
{
    /// What is behind it, at rest and under the mouse, the thumb in it and the arrows at
    /// its ends.
    static struct Colors
    {
        Brush background;
        @like("window")     Brush backgroundHot;
        @like("controlText") Brush thumb;
        @like("controlText") Brush arrow;
    }

    shared static this()
    {
        PropertyMetadata orientationMeta;
        orientationMeta.defaultValue = Value(Orientation.vertical);

        orientationProperty = Property.register("orientation",
            getRtti!Orientation(), getRtti!ScrollBar(), orientationMeta);

        PropertyMetadata viewportMeta;
        viewportMeta.defaultValue = Value(0.0f);

        viewportProperty = Property.register("viewport",
            getRtti!float(), getRtti!ScrollBar(), viewportMeta, &isLength);

        PropertyMetadata stepMeta;
        stepMeta.defaultValue = Value(16.0f);

        stepProperty = Property.register("step",
            getRtti!float(), getRtti!ScrollBar(), stepMeta, &isLength);

        PropertyMetadata draggingMeta;
        draggingMeta.defaultValue = Value(false);

        isDraggingKey = Property.registerReadOnly("isDragging",
            getRtti!bool(), getRtti!ScrollBar(), draggingMeta);

        PropertyMetadata focusableMeta;
        focusableMeta.defaultValue = Value(false);
        focusableProperty.overrideMetadata(getRtti!ScrollBar(), focusableMeta);

        scrollEvent = RoutedEvent.register("onScroll", RoutingStrategy.bubble, getRtti!ScrollBar());

        // What the parts say, wherever in the template they are.
        ButtonBase.clickEvent.registerClassHandler(getRtti!ScrollBar(), &partClicked);
        Thumb.dragStartedEvent.registerClassHandler(getRtti!ScrollBar(), &thumbDragged);
        Thumb.dragEvent.registerClassHandler(getRtti!ScrollBar(), &thumbDragged);
        Thumb.dragEndedEvent.registerClassHandler(getRtti!ScrollBar(), &thumbDragged);
    }

    static immutable(Property) orientationProperty;
    static immutable(Property) viewportProperty;
    static immutable(Property) stepProperty;
    static immutable(RoutedEvent) scrollEvent;

    /// Which way it scrolls: up and down, unless something else is said.
    @property Orientation orientation() const
    {
        return getValue(orientationProperty).get!Orientation;
    }

    /// ditto
    @property void orientation(Orientation value)
    {
        setValue(orientationProperty, Value(value));
    }

   /**
    * How much is seen at once, in the units of the range.  The thumb is as long as this
    * is of the whole, and a page is as far as this.
    *
    * With 0, which it is to begin with, nobody has said, and a page is no more than a
    * step.
    */
    @property float viewport() const
    {
        return getValue(viewportProperty).get!float;
    }

    /// ditto
    @property void viewport(float value)
    {
        setValue(viewportProperty, Value(value));
    }

    /// How far an arrow goes: 16, about a line of text, unless something else is said.
    @property float step() const
    {
        return getValue(stepProperty).get!float;
    }

    /// ditto
    @property void step(float value)
    {
        setValue(stepProperty, Value(value));
    }

   /**
    * Whether the thumb is being dragged, for a look that is another one while the scroll
    * bar is in use: the mouse need not be over it then.
    */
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
    * Raised when the user wants to go somewhere else with the scroll bar, before it has
    * gone there.  The arguments are ScrollEventArgs.
    *
    * A handler that marks it as handled has taken over: the value stays what it is until
    * somebody changes it.  Assigning it does not raise this; onPropertyChanged tells of
    * every change.
    */
    @event @property auto onScroll()
    {
        return routedAccessor(this, scrollEvent);
    }

protected:
    override void onTemplateRemoved()
    {
        super.onTemplateRemoved();

        // The end of it is told by the thumb, and that one is about to go.
        setValue(isDraggingKey, Value(false));
    }

private:
    /// Asks to go there, or as near as the range allows.
    void ask(float wanted)
    {
        immutable there = wanted < minimum ? minimum : wanted > maximum ? maximum : wanted;
        if (there == value)
            return;

        auto args = new ScrollEventArgs(scrollEvent, there);
        raiseEvent(args);

        if (!args.handled)
            offerValue(valueProperty, Value(there));
    }

    void click(Element button)
    {
        immutable page = viewport > 0 ? viewport : step;

        if (button is part("back"))
            ask(value - step);
        else if (button is part("forward"))
            ask(value + step);
        else if (button is part("pageBack"))
            ask(value - page);
        else if (button is part("pageForward"))
            ask(value + page);
    }

    void drag(Track track, ThumbDragEventArgs args)
    {
        if (args.routedEvent is Thumb.dragStartedEvent)
        {
            _startedAt = track.thumbStart;
            setValue(isDraggingKey, Value(true));
        }
        else if (args.routedEvent is Thumb.dragEndedEvent)
            setValue(isDraggingKey, Value(false));
        else if (args.routedEvent is Thumb.dragEvent)
            ask(track.valueAt(_startedAt + (track.orientation == Orientation.vertical
                                            ? args.distanceY : args.distanceX)));
    }

    static void partClicked(Element sender, RoutedEventArgs args)
    {
        auto bar = cast(ScrollBar) sender;

        // How it is made is its own business, and so is what goes on in there.
        args.handled = true;
        bar.click(args.originalSource);
    }

    static void thumbDragged(Element sender, RoutedEventArgs args)
    {
        auto bar = cast(ScrollBar) sender;
        auto track = bar.part!Track("track");

        args.handled = true;

        if (track !is null && args.originalSource is track.thumb)
            bar.drag(track, cast(ThumbDragEventArgs) args);
    }

    static bool isLength(const(Value) value)
    {
        return isFiniteNumber(value) && value.get!float >= 0;
    }

    static immutable(ReadOnlyPropertyKey) isDraggingKey;

    /// Where the thumb was when it was taken hold of.
    float _startedAt = 0;
}

/// Where the user wants to go with a scroll bar.
class ScrollEventArgs : RoutedEventArgs
{
    this(immutable(RoutedEvent) routedEvent, float value)
    {
        super(routedEvent);
        _value = value;
    }

    /// The value the scroll bar would have there, which is always one within its range.
    @property float value() pure const nothrow
    {
        return _value;
    }

private:
    float _value;
}
