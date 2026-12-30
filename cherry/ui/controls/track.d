module cherry.ui.controls.track;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import std.array : staticArray;

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform.render : Rect, Size;
import cherry.ui.controls.rangebase : isFiniteNumber;
import cherry.ui.controls.stackpanel : Orientation;
import cherry.ui.element;

/**
 * Turns a number within a range into a place, and back: the part of a scroll bar or
 * of a slider the thumb goes along.
 *
 * It has up to three elements in it, in a line: the thumb, and what lies before and
 * after it.  Those two are usually buttons that go a page back and forth.  It only
 * places them; what they are and what happens when they are used is up to the
 * control the track is a part of.
 * ---
 * Track {
 *     minimum: @minimum,
 *     maximum: @maximum,
 *     value: @value,
 *     viewport: @viewport,
 *     before: RepeatButton => pageUp { },
 *     thumb: Thumb { minHeight: 30 },
 *     after: RepeatButton => pageDown { }
 * }
 * ---
 *
 * **How long the thumb is** follows from the viewport: as much of the track as the
 * viewport is of everything there is to see, and never less than the thumb itself
 * asks for.  Without a viewport it is as long as it asks for, as in a slider.
 *
 * A track too short for the thumb does without it.
 */
class Track : Element
{
    shared static this()
    {
        PropertyMetadata orientationMeta;
        orientationMeta.defaultValue = Value(Orientation.vertical);
        orientationMeta.affectsMeasure = true;

        orientationProperty = Property.register("orientation",
            getRtti!Orientation(), getRtti!Track(), orientationMeta);

        // Where the thumb is says nothing about how much room it all needs.
        static immutable(Property) number(string name, float usual)
        {
            PropertyMetadata metadata;
            metadata.defaultValue = Value(usual);
            metadata.affectsArrange = true;

            return Property.register(name, getRtti!float(), getRtti!Track(), metadata,
                                     &isFiniteNumber);
        }

        minimumProperty = number("minimum", 0);
        maximumProperty = number("maximum", 100);
        valueProperty = number("value", 0);
        viewportProperty = number("viewport", 0);
    }

    static immutable(Property) orientationProperty;
    static immutable(Property) minimumProperty;
    static immutable(Property) maximumProperty;
    static immutable(Property) valueProperty;
    static immutable(Property) viewportProperty;

    /// Which way the track runs.  Down, unless something else is said.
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
    * The range, and the number in it that the thumb stands at.
    *
    * They are taken as they come, for they are those of the control the track is a
    * part of, and arrive one after another.  Where they do not fit together the
    * thumb stands at the nearer end.
    */
    @property float minimum() const
    {
        return getValue(minimumProperty).get!float;
    }

    /// ditto
    @property void minimum(float value)
    {
        setValue(minimumProperty, Value(value));
    }

    /// ditto
    @property float maximum() const
    {
        return getValue(maximumProperty).get!float;
    }

    /// ditto
    @property void maximum(float value)
    {
        setValue(maximumProperty, Value(value));
    }

    /// ditto
    @property float value() const
    {
        return getValue(valueProperty).get!float;
    }

    /// ditto
    @property void value(float value)
    {
        setValue(valueProperty, Value(value));
    }

   /**
    * How much is seen at once, in the units of the range, or 0 when that means
    * nothing.  The range is what is left over: with 1000 to see and a viewport of
    * 300 it goes from 0 to 700.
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

    /// What goes along the track, or null.  See Border.child for what assigning one
    /// comes to.
    final @property inout(Element) thumb() inout pure nothrow @safe @nogc
    {
        return _thumb.element;
    }

    /// ditto
    final @property void thumb(Element value)
    {
        replaceChild(_thumb, value);
    }

    /// What lies between the beginning of the track and the thumb, or null.
    final @property inout(Element) before() inout pure nothrow @safe @nogc
    {
        return _before.element;
    }

    /// ditto
    final @property void before(Element value)
    {
        replaceChild(_before, value);
    }

    /// What lies between the thumb and the end of the track, or null.
    final @property inout(Element) after() inout pure nothrow @safe @nogc
    {
        return _after.element;
    }

    /// ditto
    final @property void after(Element value)
    {
        replaceChild(_after, value);
    }

   /**
    * How far the thumb is from the beginning of the track, and how much of the track
    * it takes, by the values there are now and the size of the last layout.
    *
    * It is drawn at whole pixels, and this is where it would be without that.
    */
    @property float thumbStart()
    {
        return share * (length - thumbLength);
    }

    /// ditto
    @property float thumbLength()
    {
        return thumbLengthIn(length);
    }

   /**
    * The number the thumb would stand at if it began at this distance from the
    * beginning of the track.  Beyond the ends it is the one at the end.
    *
    * Dragging is this, with where the thumb was and how far it has been dragged:
    * ---
    * value = track.valueAt(startedAt + args.distanceY);
    * ---
    */
    float valueAt(float thumbStart)
    {
        immutable room = length - thumbLength;

        if (!(thumbStart > 0) || !(room > 0) || !(maximum > minimum))
            return minimum;

        // Not left to the arithmetic: the end has to be reached.
        if (thumbStart >= room)
            return maximum;

        return minimum + cast(float) (cast(double) thumbStart / room * (cast(double) maximum - minimum));
    }

    /// The elements as the tree sees them; see Element.logicalChildren.
    override @property ChildrenView logicalChildren()
    {
        Element[3] now;
        size_t count;

        foreach (element; [_before.element, _thumb.element, _after.element].staticArray)
            if (element !is null)
                now[count++] = element;

        // Another array for other elements, since somebody may be walking the one
        // there was, and the same one for the same, so that walking allocates
        // nothing.
        if (!isSame(_all, now[0 .. count]))
            _all = now[0 .. count].dup;

        return ChildrenView(_all);
    }

    /// ditto
    override @property size_t childCount() const pure nothrow @nogc
    {
        return _before.count + _thumb.count + _after.count;
    }

protected:
    override void detachChild(Element child)
    {
        if (child is thumb)
            thumb = null;
        else if (child is before)
            before = null;
        else
        {
            assert(child is after);
            after = null;
        }
    }

   /**
    * Asks for as much as the thumb does along the track, if there is as much, and
    * across it for as much as the widest of the three.
    */
    override Size measureOverride(Size availableSize)
    {
        // Along the track they are as long as the track makes them.  What the thumb
        // would like to be is the least it will get.
        immutable room = isVertical ? Size(availableSize.width, float.infinity)
                                    : Size(float.infinity, availableSize.height);
        float across = 0;

        foreach (child; visualChildren)
        {
            child.measure(room);

            immutable wanted = isVertical ? child.desiredSize.width : child.desiredSize.height;
            if (wanted > across)
                across = wanted;
        }

        // No more than there is: a track that got less than it asked for would be laid
        // out in what it asked for and cut off, thumb and all.
        immutable offered = isVertical ? availableSize.height : availableSize.width;
        immutable along = leastThumb < offered ? leastThumb : offered;

        return isVertical ? Size(across, along) : Size(along, across);
    }

    override Size arrangeOverride(Size finalSize)
    {
        import std.math.rounding : round;

        immutable all = isVertical ? finalSize.height : finalSize.width;
        immutable exact = thumbLengthIn(all);

        // At whole pixels, or both its ends would be blurred, and differently at
        // every step.  But not beyond the end.
        immutable rounded = round(exact);
        immutable taken = rounded < all ? rounded : all;
        immutable wanted = round(share * (all - exact));
        immutable start = wanted < all - taken ? wanted : all - taken;

        void put(Element element, float from, float size)
        {
            if (element !is null)
                element.arrange(isVertical ? Rect(0, from, finalSize.width, size)
                                           : Rect(from, 0, size, finalSize.height));
        }

        put(before, 0, start);
        put(thumb, start, taken);
        put(after, start + taken, all - start - taken);

        return finalSize;
    }

private:
    @property bool isVertical() const
    {
        return orientation == Orientation.vertical;
    }

    @property float length() const
    {
        return isVertical ? actualHeight : actualWidth;
    }

    /// How much of the way the thumb has gone: from 0 to 1.
    @property float share() const
    {
        immutable range = cast(double) maximum - minimum;
        immutable gone = cast(double) value - minimum;

        return !(range > 0) || !(gone > 0) ? 0 : gone < range ? gone / range : 1;
    }

    /// What the thumb asks for along the track.
    @property float leastThumb()
    {
        auto element = thumb;
        return element is null ? 0
             : isVertical ? element.desiredSize.height : element.desiredSize.width;
    }

    float thumbLengthIn(float all)
    {
        if (thumb is null || !thumb.visible)
            return 0;

        immutable seen = viewport;
        immutable range = maximum > minimum ? cast(double) maximum - minimum : 0;
        immutable part = seen > 0 ? cast(float) (all * (seen / (range + seen))) : 0;
        immutable least = leastThumb;

        return least > all ? 0 : part > least ? part : least;
    }

    static bool isSame(scope const(Element)[] a, scope const(Element)[] b) pure nothrow @nogc
    {
        if (a.length != b.length)
            return false;

        foreach (i, element; a)
            if (element !is b[i])
                return false;

        return true;
    }

    OnlyChild _before;
    OnlyChild _thumb;
    OnlyChild _after;
    Element[] _all;
}

version (unittest)
{
    import std.math.operations : isClose;

    /// A track with all three in it, laid out in 20 by 200.
    private Track bench()
    {
        auto track = new Track;
        track.before = new Element;
        track.thumb = new Element;
        track.after = new Element;
        track.thumb.minHeight = 30;
        track.lay();
        return track;
    }

    private void lay(Track track, float width = 20, float height = 200)
    {
        track.measure(Size(width, height));
        track.arrange(Rect(0, 0, width, height));
    }

    /// Where the thumb is, with the other two checked to fill what it leaves.
    private float[2] place(Track track)
    {
        immutable before = track.before.arrangedRect;
        auto thumb = track.thumb.arrangedRect;
        immutable after = track.after.arrangedRect;

        // One that got no room keeps its size, and nothing of it is shown.
        if (track.thumbLength == 0)
        {
            track.updateReach();
            assert(track.thumb.lastReach.empty);
            thumb = track.orientation == Orientation.vertical
                ? Rect(0, after.y, 20, 0) : Rect(after.x, 0, 0, 20);
        }

        if (track.orientation == Orientation.vertical)
        {
            assert(before.y == 0 && before.height == thumb.y && thumb.width == track.actualWidth);
            assert(after.y == thumb.y + thumb.height && after.y + after.height == track.actualHeight);
            return [thumb.y, thumb.height];
        }

        assert(before.x == 0 && before.width == thumb.x && thumb.height == track.actualHeight);
        assert(after.x == thumb.x + thumb.width && after.x + after.width == track.actualWidth);
        return [thumb.x, thumb.width];
    }
}

unittest
{
    // Without a viewport the thumb is as long as it asks for and goes from one end
    // to the other.
    auto track = bench();
    assert(track.desiredSize == Size(0, 30));
    assert(track.place == [0, 30]);

    track.value = 50;
    track.lay();
    assert(track.place == [85, 30]);

    track.value = 100;
    track.lay();
    assert(track.place == [170, 30]);

    track.minimum = -100;
    track.value = -50;
    track.lay();
    assert(track.place == [43, 30], "at whole pixels");
    assert(track.thumbStart == 42.5f && track.thumbLength == 30);
}

unittest
{
    // With one it is as long as what is seen is of the whole.
    auto track = bench();
    track.maximum = 700;
    track.viewport = 300;
    track.lay();
    assert(track.place == [0, 60]);

    track.value = 350;
    track.lay();
    assert(track.place == [70, 60]);
    track.value = 700;
    track.lay();
    assert(track.place == [140, 60]);

    // But no shorter than it asks for, and then it still reaches both ends.
    track.maximum = 100_000;
    track.value = 100_000;
    track.lay();
    assert(track.place == [170, 30]);

    // With nothing left over it fills the track.
    track.maximum = 0;
    track.lay();
    assert(track.place == [0, 200]);
}

unittest
{
    // From left to right the same.
    auto track = new Track;
    track.orientation = Orientation.horizontal;
    track.before = new Element;
    track.thumb = new Element;
    track.after = new Element;
    track.thumb.minWidth = 30;
    track.before.height = 12;
    track.maximum = 700;
    track.viewport = 300;
    track.value = 350;
    track.lay(200, 20);

    assert(track.desiredSize == Size(30, 12));
    assert(track.thumb.arrangedRect == Rect(70, 0, 60, 20));
    assert(track.place == [70, 60]);
    assert(track.valueAt(70) == 350);
}

unittest
{
    // A place says the number that puts the thumb there, wherever that is.
    auto track = bench();
    track.minimum = 50;
    track.maximum = 1050;
    track.viewport = 250;
    track.lay();
    assert(track.thumbLength == 40);

    foreach (y; 0 .. 161)
    {
        track.value = track.valueAt(y);
        assert(track.thumbStart.isClose(y, 1e-4, 1e-4));
        track.lay();
        assert(track.place == [y, 40]);
    }

    assert(track.valueAt(0) == 50 && track.valueAt(-70) == 50);
    assert(track.valueAt(160) == 1050 && track.valueAt(900) == 1050);

    // The ends are reached exactly, also where the numbers are large.
    track.maximum = 7_654_321;
    assert(track.valueAt(1000) == track.maximum);

    // Nowhere to go.
    track.maximum = 50;
    assert(track.valueAt(30) == 50);
}

unittest
{
    // Numbers that do not fit together, as they may on the way from one state to
    // another.
    auto track = bench();
    track.value = 900;
    track.lay();
    assert(track.place == [170, 30]);
    track.value = -900;
    track.lay();
    assert(track.place == [0, 30]);
    track.maximum = -50;
    track.lay();
    assert(track.place == [0, 30]);
}

unittest
{
    // Too short for the thumb.
    auto track = bench();
    track.value = 50;
    track.lay(20, 29);
    assert(track.place == [15, 0]);
    assert(track.valueAt(10) > 0);

    track.lay(20, 30);
    assert(track.place == [0, 30]);
    assert(track.valueAt(10) == 0, "and here it has nowhere to go");

    track.lay(20, 0);
    assert(track.place == [0, 0]);
}

unittest
{
    // Any of the three may be missing, or not to be seen.
    auto track = new Track;
    track.lay();
    assert(track.childCount == 0 && track.desiredSize == Size(0, 0));

    track.before = new Element;
    track.value = 25;
    track.lay();
    assert(track.before.arrangedRect == Rect(0, 0, 20, 50), "which makes it a progress bar");

    track = bench();
    track.thumb.visible = false;
    track.value = 25;
    track.lay();
    assert(track.before.actualHeight == 50 && track.after.actualHeight == 150);
}

unittest
{
    // The three are children like any others.
    import std.algorithm.comparison : equal;
    import std.exception : assertThrown;

    auto track = new Track;
    auto before = new Element;
    auto thumb = new Element;
    auto after = new Element;

    track.after = after;
    track.thumb = thumb;
    track.before = before;
    assert(track.logicalChildren.equal!"a is b"([before, thumb, after]));
    assert(track.childCount == 3 && thumb.parent is track);

    // Whoever walks them is not disturbed by a change.
    auto walked = track.logicalChildren;
    thumb.detach();
    assert(track.thumb is null && thumb.parent is null && track.childCount == 2);
    assert(walked.equal!"a is b"([before, thumb, after]));
    assert(track.logicalChildren.equal!"a is b"([before, after]));

    auto other = new Element;
    track.after = other;
    assert(after.parent is null && track.logicalChildren.equal!"a is b"([before, other]));
    before.detach();
    other.detach();
    assert(track.childCount == 0 && track.logicalChildren.empty);

    // One that has a place already has to leave it first.
    track.before = before;
    assertThrown!ElementParentException(track.after = before);
    assert(track.before is before && track.after is null);
}
