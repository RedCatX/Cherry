module cherry.ui.media.brush;

/*
 * A module constructor here is safe, and for the reason the controls package
 * already relies on: the imports of this package run one way.  It imports the
 * core and the drawing model; nothing in either imports it back.
 *
 * The rule this subpackage lives by, same as controls: import downwards only.
 * Not in a unittest either: element.d gets here by way of the palette, so a test
 * that needs an element is somewhere else.
 */

import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform.render : Color, GradientPaint, GradientSpread, GradientStop,
                                LinearGradientPaint, Paint, Point, RadialGradientPaint,
                                SolidPaint;

/**
 * Something to fill a shape with: a colour, a ramp between colours, and later
 * an image or a pattern.
 *
 * **It has properties and no place.**  One brush fills any number of elements at
 * a time, so there is no parent it could have, no style that would be meant for it
 * and nothing it could inherit.  Its properties can be bound all the same: a
 * binding written in markup starts from the object the markup belongs to, and
 * needs no tree to find it.
 *
 * **It can be frozen**, and then it stays as it is and is good for every thread;
 * see Freezable.  One that is not belongs to the thread that has made it.
 *
 * The drawing model does not see any of this: it sees the Paint interface,
 * which is the little of a brush a backend can act on.  See render.d for why
 * that seam has to be an interface rather than this class.
 */
abstract class Brush : Freezable, Paint
{
   /**
    * The markup spelling: a colour, made into the solid brush of it --
    * `background: "#ff0000"` paints red, the way WPF's BrushConverter reads
    * the same attribute.  The forms of the colour are Color.fromJuice's.
    *
    * The one converter in the framework that runs when the generated code
    * runs rather than when it compiles: a brush is a CherryObject, it binds to
    * its thread's dispatcher as it is built, and no dispatcher exists at
    * compile time.  What that costs is that a misspelled colour here is an
    * exception while the window is being put together, not a build error --
    * see juiceLiteral in cherry.core.juice for the two paths.
    */
    static Brush fromJuice(string s)
    {
        import cherry.ui.media.brush : SolidColorBrush;

        return new SolidColorBrush(Color.fromJuice(s));
    }

   /**
    * Changes whenever anything about this brush changes how it looks.
    *
    * A backend caches the device resource it builds from a brush and needs to
    * know when that copy is stale.  Every property write goes through
    * onPropertyChanged, so counting there catches all of them without any
    * property having to remember to say so.
    *
    * Starts at one, so that a cache using zero for "nothing built yet" cannot
    * mistake a brand-new brush for one it has already seen.
    */
    @property ulong revision() const
    {
        return _revision;
    }

protected:
   /**
    * The first use of this hook for something other than layout.
    *
    * A brush has nothing to invalidate -- it does not know who is painted with
    * it, and deliberately: a brush shared by fifty elements would otherwise
    * have to keep fifty back-references alive.  All it does is admit that it
    * has changed, and leave whoever cares to notice.  An element that has it in
    * a property does so before the next frame; see Element.catchUp.
    */
    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        super.propertyChangedInternal(property, metadata, oldValue, newValue);

        ++_revision;
    }

private:
    ulong _revision = 1;
}

/**
 * One colour everywhere -- the brush almost everything is painted with.
 */
class SolidColorBrush : Brush, SolidPaint
{
    shared static this()
    {
        PropertyMetadata colorMeta;
        colorMeta.defaultValue = Value(Color.black);

        colorProperty = Property.register("color",
            getRtti!Color(), getRtti!SolidColorBrush(), colorMeta);
    }

    static immutable(Property) colorProperty;

    this()
    {
    }

    /// ditto
    this(Color color)
    {
        this.color = color;
    }

    /// The colour to fill with.  Black until told otherwise.
    @property Color color() const
    {
        return getValue(colorProperty).get!Color;
    }

    /// ditto
    @property void color(Color value)
    {
        setValue(colorProperty, Value(value));
    }
}

/**
 * A ramp between colours -- what the ramp is made of and what happens past its
 * ends.  Where the ramp runs is left to the subclass, because that is the only
 * thing a linear and a radial gradient disagree about.
 */
abstract class GradientBrush : Brush, GradientPaint
{
    shared static this()
    {
        PropertyMetadata stopsMeta;
        stopsMeta.defaultValue = Value(cast(GradientStop[]) null);

        stopsProperty = Property.register("stops",
            getRtti!(GradientStop[])(), getRtti!GradientBrush(), stopsMeta);

        PropertyMetadata spreadMeta;
        spreadMeta.defaultValue = Value(GradientSpread.pad);

        spreadProperty = Property.register("spread",
            getRtti!GradientSpread(), getRtti!GradientBrush(), spreadMeta);
    }

    static immutable(Property) stopsProperty;
    static immutable(Property) spreadProperty;

   /**
    * The colours of the ramp and how far along each sits.
    *
    * An ordinary property although it holds an array, because a Value compares
    * a dynamic array by its contents: assigning a different array of the same
    * stops is correctly not a change, so it does not bump the revision and does
    * not throw away a cached device resource.
    *
    * Empty by default, which paints nothing.  A gradient with no colours has
    * nothing to say, and inventing two would be inventing a look.
    */
    @property const(GradientStop)[] stops() const
    {
        return getValue(stopsProperty).get!(GradientStop[]);
    }

    /// ditto
    @property void stops(const(GradientStop)[] value)
    {
        // A copy, so that nothing done to the array later changes the ramp unseen.
        setValue(stopsProperty, Value(value.dup));
    }

    /// What the gradient does outside the span between its ends.
    @property GradientSpread spread() const
    {
        return getValue(spreadProperty).get!GradientSpread;
    }

    /// ditto
    @property void spread(GradientSpread value)
    {
        setValue(spreadProperty, Value(value));
    }
}

/**
 * A ramp along a straight line.
 *
 * The ends are fractions of whatever is being filled, so the defaults -- (0, 0)
 * to (0, 1) -- mean top to bottom at any size.  That is the direction almost
 * every button, header and panel is shaded in, and it is the one a control can
 * ask for without knowing how big the layout will make it.
 *
 * With a `length` the ramp is that long at any size, and begins at `start` just the
 * same.  The border of a button in Windows 11 is made that way: a shadow along its
 * lower edge that is as deep on a tall button as on a flat one.
 * ---
 * LinearGradientBrush {
 *     start: "0,1", end: "0,0", length: 3,
 *     stops: ["#29000000 0.33", "#0f000000 1"]
 * }
 * ---
 */
class LinearGradientBrush : GradientBrush, LinearGradientPaint
{
    shared static this()
    {
        PropertyMetadata startMeta;
        startMeta.defaultValue = Value(Point(0, 0));

        startProperty = Property.register("start",
            getRtti!Point(), getRtti!LinearGradientBrush(), startMeta);

        PropertyMetadata endMeta;
        endMeta.defaultValue = Value(Point(0, 1));

        endProperty = Property.register("end",
            getRtti!Point(), getRtti!LinearGradientBrush(), endMeta);

        // NaN is what the drawing model takes for "not said", and unlike an empty
        // Value it can be compared with a number and bound to one.
        PropertyMetadata lengthMeta;
        lengthMeta.defaultValue = Value(float.nan);

        lengthProperty = Property.register("length",
            getRtti!float(), getRtti!LinearGradientBrush(), lengthMeta, &isUsableLength);
    }

    static immutable(Property) startProperty;
    static immutable(Property) endProperty;
    static immutable(Property) lengthProperty;

    this()
    {
    }

   /**
    * The two-colour case, which is most of them: from one colour at the start
    * of the ramp to another at its end.
    */
    this(Color from, Color to)
    {
        stops = [GradientStop(0, from), GradientStop(1, to)];
    }

    /// Where the ramp begins and ends, as fractions of what is being filled.
    @property Point start() const
    {
        return getValue(startProperty).get!Point;
    }

    /// ditto
    @property void start(Point value)
    {
        setValue(startProperty, Value(value));
    }

    /// ditto
    @property Point end() const
    {
        return getValue(endProperty).get!Point;
    }

    /// ditto
    @property void end(Point value)
    {
        setValue(endProperty, Value(value));
    }

   /**
    * How long the ramp is, in device-independent units, starting out from `start` in
    * the direction of `end`.  NaN, which is what it is to begin with, takes it all
    * the way to `end`.
    */
    @property float length() const
    {
        return getValue(lengthProperty).get!float;
    }

    /// ditto
    @property void length(float value)
    {
        setValue(lengthProperty, Value(value));
    }

private:
    static bool isUsableLength(const(Value) value)
    {
        import std.math : isNaN;

        immutable length = value.get!float;
        return isNaN(length) || (length > 0 && length < float.infinity);
    }
}

/**
 * A ramp from a point outwards: a spot of light, or something round that is lit from a
 * side.
 * ---
 * RadialGradientBrush {
 *     center: "0.25,0.25", radius: 0.75,
 *     stops: ["#e5e5e5 0.1", "#5dcedd 0.35", "#0b82c7 1"]
 * }
 * ---
 *
 * Everything is in fractions of whatever is being filled, as in the linear one, and the
 * defaults go from the middle to all four sides.  On something that is no square the
 * ramp is an ellipse for that reason.
 */
class RadialGradientBrush : GradientBrush, RadialGradientPaint
{
    shared static this()
    {
        PropertyMetadata centerMeta;
        centerMeta.defaultValue = Value(Point(0.5, 0.5));

        centerProperty = Property.register("center",
            getRtti!Point(), getRtti!RadialGradientBrush(), centerMeta);

        // NaN is for "not said", as it is for the length of a linear gradient.
        PropertyMetadata originMeta;
        originMeta.defaultValue = Value(Point(float.nan, float.nan));

        originProperty = Property.register("origin",
            getRtti!Point(), getRtti!RadialGradientBrush(), originMeta);

        PropertyMetadata radiusMeta;
        radiusMeta.defaultValue = Value(0.5f);

        radiusProperty = Property.register("radius",
            getRtti!float(), getRtti!RadialGradientBrush(), radiusMeta, &isUsableRadius);
    }

    static immutable(Property) centerProperty;
    static immutable(Property) originProperty;
    static immutable(Property) radiusProperty;

    this()
    {
    }

    /// The two-colour case: from one colour in the middle to another at the sides.
    this(Color from, Color to)
    {
        stops = [GradientStop(0, from), GradientStop(1, to)];
    }

    /// The middle of the ellipse that the ramp goes to.
    @property Point center() const
    {
        return getValue(centerProperty).get!Point;
    }

    /// ditto
    @property void center(Point value)
    {
        setValue(centerProperty, Value(value));
    }

   /**
    * Where the ramp begins.  NaN, which is what it is to begin with, is for the center,
    * wherever that is.  WPF has the middle of the whole instead, and so wants to be told
    * the same place twice by whoever moves the center.
    *
    * It should be inside of the ellipse.  From a place outside there is no ramp to most
    * of its edge.
    */
    @property Point origin() const
    {
        return getValue(originProperty).get!Point;
    }

    /// ditto
    @property void origin(Point value)
    {
        setValue(originProperty, Value(value));
    }

    /// How far from the center the ramp ends, as a fraction of the width across and of
    /// the height down.
    @property float radius() const
    {
        return getValue(radiusProperty).get!float;
    }

    /// ditto
    @property void radius(float value)
    {
        setValue(radiusProperty, Value(value));
    }

private:
    static bool isUsableRadius(const(Value) value)
    {
        immutable radius = value.get!float;
        return radius > 0 && radius < float.infinity;
    }
}

unittest
{
    // A brush with nothing said about it, and the revision that a cache reads.
    auto brush = new SolidColorBrush;

    assert(brush.color == Color.black);
    assert(brush.revision == 1, "not zero, which is what a cache means by nothing built yet");

    immutable was = brush.revision;
    brush.color = Color.white;
    assert(brush.color == Color.white);
    assert(brush.revision > was, "a different look is a different revision");

    // Writing the same value again is not a change, so nothing downstream has
    // to rebuild anything.
    immutable settled = brush.revision;
    brush.color = Color.white;
    assert(brush.revision == settled);

    assert(new SolidColorBrush(Color.rgb(1, 0, 0)).color == Color.rgb(1, 0, 0));
}

unittest
{
    // A gradient says where it runs, what it is made of, and what happens past
    // the ends.
    auto brush = new LinearGradientBrush(Color.rgb(1, 0, 0), Color.rgb(0, 0, 1));

    assert(brush.start == Point(0, 0) && brush.end == Point(0, 1), "top to bottom");
    assert(brush.spread == GradientSpread.pad);

    assert(brush.stops.length == 2);
    assert(brush.stops[0] == GradientStop(0, Color.rgb(1, 0, 0)));
    assert(brush.stops[1] == GradientStop(1, Color.rgb(0, 0, 1)));

    // Every property of a gradient moves the revision, not just the colours.
    immutable was = brush.revision;
    brush.end = Point(1, 0);
    assert(brush.revision > was);

    immutable moved = brush.revision;
    brush.spread = GradientSpread.reflect;
    assert(brush.revision > moved);

    // The same ramp given again is the same ramp: a dynamic array in a Value
    // compares by content, so nothing downstream is asked to rebuild.
    immutable settled = brush.revision;
    brush.stops = [GradientStop(0, Color.rgb(1, 0, 0)), GradientStop(1, Color.rgb(0, 0, 1))];
    assert(brush.revision == settled);

    auto bare = new LinearGradientBrush;
    assert(bare.stops.length == 0, "no colours means nothing to paint, not a guess");
}

unittest
{
    import std.exception : assertThrown;
    import std.math : isNaN;
    import cherry.core.property : propertyOf;

    // A ramp of a set length says so, and one that was not told has none.
    auto brush = new LinearGradientBrush(Color.black, Color.white);
    assert(isNaN(brush.length));

    immutable was = brush.revision;
    brush.length = 3;
    assert(brush.length == 3 && brush.revision > was);

    // It is a length: there is no ramp of nothing, or one that never ends.
    foreach (wrong; [0, -3, float.infinity])
        assertThrown(brush.length = wrong);

    brush.length = float.nan;
    assert(isNaN(brush.length), "and it can be taken back");

    // Registered under the names they are read by, which markup goes by.
    assert(propertyOf!(LinearGradientBrush, "start").name == "start");
    assert(propertyOf!(LinearGradientBrush, "end").name == "end");
}

unittest
{
    import std.exception : assertThrown;
    import std.math : isNaN;
    import cherry.platform.render : RadialRamp, Rect, rampOf;

    // From the middle outwards, and with nothing said about where it begins.
    auto brush = new RadialGradientBrush(Color.white, Color.black);
    assert(brush.center == Point(0.5, 0.5) && brush.radius == 0.5f);
    assert(isNaN(brush.origin.x) && isNaN(brush.origin.y));
    assert(brush.spread == GradientSpread.pad && brush.stops.length == 2);
    assert(new RadialGradientBrush().stops.length == 0);

    // Each of its properties makes it look different.
    ulong was = brush.revision;

    void expectChange()
    {
        assert(brush.revision > was);
        was = brush.revision;
    }

    brush.center = Point(0.25, 0.25);
    expectChange();
    brush.radius = 0.75;
    expectChange();

    immutable bounds = Rect(0, 0, 8, 8);
    assert(rampOf(brush, bounds) == RadialRamp(Point(2, 2), Point(2, 2), 6, 6),
           "the beginning goes with the center");

    brush.origin = Point(0.5, 0.25);
    expectChange();
    assert(rampOf(brush, bounds) == RadialRamp(Point(4, 2), Point(2, 2), 6, 6));

    // There is no ramp of nothing, or one that never ends.
    foreach (wrong; [0, -1, float.infinity, float.nan])
        assertThrown(brush.radius = wrong);

    assert(brush.radius == 0.75f);

    // The drawing model sees a gradient, and not a linear one.
    Paint seen = brush;
    assert(cast(RadialGradientPaint) seen !is null && cast(GradientPaint) seen !is null);
    assert(cast(LinearGradientPaint) seen is null);

    brush.freeze();
    assertThrown(brush.center = Point(0, 0));
    assertThrown(brush.origin = Point(0, 0));
    assertThrown(brush.radius = 1);
    assertThrown(brush.stops = null);
    assert(brush.revision == was);
}

unittest
{
    import std.exception : assertThrown;

    // A frozen brush stays as it is, whichever of its properties is tried, and so
    // does the revision that a cache goes by.
    auto flat = new SolidColorBrush(Color.white);
    immutable before = flat.revision;
    flat.freeze();
    assertThrown(flat.color = Color.black);
    assert(flat.color == Color.white && flat.revision == before);

    auto ramp = new LinearGradientBrush(Color.black, Color.white);
    ramp.length = 3;
    immutable was = ramp.revision;
    ramp.freeze();

    assertThrown(ramp.stops = null);
    assertThrown(ramp.spread = GradientSpread.repeat);
    assertThrown(ramp.start = Point(1, 1));
    assertThrown(ramp.end = Point(1, 1));
    assertThrown(ramp.length = 4);
    assert(ramp.stops.length == 2 && ramp.length == 3 && ramp.revision == was);
}

unittest
{
    // A brush is what a drawing context is handed, and the whole of what the
    // drawing model can see of it is the Paint side.  This is that seam read
    // from the outside: the model's vocabulary, answered by the object's.
    import cherry.platform.render : RecordingContext, Rect;

    auto flat = new SolidColorBrush(Color.rgb(0.2, 0.4, 0.6));
    auto ramp = new LinearGradientBrush(Color.rgb(1, 0, 0), Color.rgb(0, 0, 1));
    ramp.end = Point(1, 0);
    ramp.spread = GradientSpread.repeat;

    auto context = new RecordingContext;
    context.fillRectangle(Rect(0, 0, 100, 50), flat);
    context.fillRectangle(Rect(0, 0, 100, 50), ramp);

    // A flat paint resolves to its colour, which is what almost every test
    // wants to read.
    assert(context.entries[0].color == Color.rgb(0.2, 0.4, 0.6));
    assert(cast(SolidPaint) context.entries[0].paint !is null);
    assert(cast(GradientPaint) context.entries[0].paint is null);

    // A gradient has no one colour, so it says so and is read through its own
    // side of the seam.
    assert(context.entries[1].color == Color.transparent,
           "no single colour stands for a ramp");

    auto seen = cast(LinearGradientPaint) context.entries[1].paint;
    assert(seen !is null);
    assert(seen.start == Point(0, 0) && seen.end == Point(1, 0), "left to right");
    assert(seen.spread == GradientSpread.repeat);
    assert(seen.stops.length == 2 && seen.stops[1].color == Color.rgb(0, 0, 1));
    assert(seen.revision == ramp.revision);
}

unittest
{
    import std.exception : assertThrown;

    // A colour becomes the solid brush of it.
    auto red = cast(SolidColorBrush) Brush.fromJuice("#ff0000");
    assert(red !is null);
    assert(red.color == Color.rgb(1, 0, 0));

    // Made fresh each time, like every other `new`.
    assert(Brush.fromJuice("#ff0000") !is red);

    // The colour's own refusals travel out through it -- at run time here,
    // which is the price of the reference path.
    assertThrown(Brush.fromJuice("crimson"));
}
