module cherry.ui.controls.polygon;

/*
 * This module must not import control.d, content.d or the window, not even from
 * a unittest, for the reason border.d's banner gives: the looks of the controls
 * are made of it.
 */

import cherry.core.property : Property, PropertyMetadata;
import cherry.core.rtti : getRtti;
import cherry.core.value : Value;
import cherry.platform.render : DrawingContext, Point, Rect, Size;
import cherry.ui.element;
import cherry.ui.media.brush : Brush;

/**
 * A shape with straight sides, filled with a brush: the arrow of a scroll bar, say.
 *
 * ---
 * Polygon {
 *     points: ["0,6", "4,0", "8,6"],
 *     fill: "#72000000"
 * }
 * ---
 *
 * It is drawn where its points say, counted from its upper left corner, and is large
 * enough to hold them.  More room makes it no larger; where it is in there is up to its
 * alignment.
 *
 * An arrow could be a character of a font with icons as well, but which of those there
 * are depends on the version of Windows.  This looks the same everywhere.
 */
class Polygon : Element
{
    shared static this()
    {
        PropertyMetadata pointsMeta;
        pointsMeta.defaultValue = Value(cast(immutable(Point)[]) null);
        pointsMeta.affectsMeasure = true;
        pointsMeta.affectsRender = true;

        pointsProperty = Property.register("points",
            getRtti!(immutable(Point)[])(), getRtti!Polygon(), pointsMeta, &areUsable);

        // Unset, for the reason border.d gives: a brush cannot be made this early.
        PropertyMetadata fillMeta;
        fillMeta.defaultValue = Value.init;
        fillMeta.affectsRender = true;

        fillProperty = Property.register("fill",
            getRtti!Brush(), getRtti!Polygon(), fillMeta);
    }

    static immutable(Property) pointsProperty;
    static immutable(Property) fillProperty;

   /**
    * The corners, one after the other all the way round; from the last one it goes back
    * to the first by itself.  With fewer than three there is nothing to fill.
    *
    * Where the outline crosses itself, what it goes round twice is left out.
    */
    @property immutable(Point)[] points() const
    {
        return getValue(pointsProperty).get!(immutable(Point)[]);
    }

    /// ditto
    @property void points(immutable(Point)[] value)
    {
        setValue(pointsProperty, Value(value));
    }

    /// What it is filled with.  Nothing is drawn without.
    @property Brush fill() const
    {
        auto value = getValue(fillProperty);
        return value.empty ? null : value.get!Brush;
    }

    /// ditto
    @property void fill(Brush value)
    {
        setValue(fillProperty, Value(value));
    }

    /// Its own box and the shape, which reaches out of it with a point left of the
    /// corner or above.
    override @property Rect renderBounds()
    {
        return super.renderBounds.unite(Rect.around(points));
    }

    /// Whether the point is on the shape: what is beside it belongs to what is behind.
    override bool containsPoint(Point point)
    {
        auto corners = points;
        bool inside;

        // Each side that is crossed on the way from there to the right changes it.
        foreach (i, to; corners)
        {
            immutable from = corners[i > 0 ? i - 1 : $ - 1];

            if ((from.y > point.y) != (to.y > point.y)
                && point.x < from.x + (to.x - from.x) * (point.y - from.y) / (to.y - from.y))
                inside = !inside;
        }

        return inside;
    }

protected:
    override Size measureOverride(Size availableSize)
    {
        immutable around = Rect.around(points);
        return Size(around.right > 0 ? around.right : 0, around.bottom > 0 ? around.bottom : 0);
    }

    override Size arrangeOverride(Size finalSize)
    {
        return finalSize;
    }

    override void onRender(DrawingContext context)
    {
        if (auto brush = fill)
            context.fillPolygon(points, brush);
    }

private:
    static bool areUsable(const(Value) value)
    {
        foreach (point; value.get!(immutable(Point)[]))
            if (!(point.x > -float.infinity && point.x < float.infinity
                  && point.y > -float.infinity && point.y < float.infinity))
                return false;

        return true;
    }
}

version (unittest)
{
    import cherry.core.juice.compiler : JuiceCompiler;
    import cherry.platform.render : Color, RecordingContext;
    import cherry.ui.media.brush : SolidColorBrush;

    import std.exception : assertThrown;
}

unittest
{
    // As large as its points need, and drawn where they are.
    auto arrow = new Polygon;
    arrow.measure(Size(100, 100));
    assert(arrow.desiredSize == Size(0, 0));

    arrow.points = [Point(2, 6), Point(6, 1), Point(10, 6)];
    arrow.measure(Size(100, 100));
    assert(arrow.desiredSize == Size(10, 6));
    arrow.arrange(Rect(20, 30, 50, 50));

    auto unpainted = new RecordingContext;
    arrow.renderSubtree(unpainted);
    assert(unpainted.entries.length == 0);

    arrow.fill = new SolidColorBrush(Color.black);
    auto context = new RecordingContext;
    arrow.renderSubtree(context);
    assert(context.entries.length == 1);
    assert(context.entries[0].kind == RecordingContext.Kind.fillPolygon);
    assert(context.entries[0].points == [Point(22, 36), Point(26, 31), Point(30, 36)]);
    assert(context.entries[0].color == Color.black);

    // A point outside sticks out, and is told of so that it gets repainted.
    assert(arrow.renderBounds == Rect(0, 0, 50, 50));
    arrow.points = [Point(-5, 6), Point(6, -3), Point(10, 6)];
    assert(arrow.renderBounds == Rect(-5, -3, 55, 53));
    arrow.measure(Size(100, 100));
    assert(arrow.desiredSize == Size(10, 6));

    assertThrown(arrow.points = [Point(0, 0), Point(float.nan, 0), Point(1, 1)]);
    assertThrown(arrow.points = [Point(0, 0), Point(0, float.infinity), Point(1, 1)]);
}

unittest
{
    // Only the shape can be hit, not the box around it.
    auto arrow = new Polygon;
    arrow.points = [Point(0, 6), Point(4, 0), Point(8, 6)];
    arrow.measure(Size(8, 6));
    arrow.arrange(Rect(0, 0, 8, 6));

    assert(arrow.containsPoint(Point(4, 1)) && arrow.containsPoint(Point(1, 5)));
    assert(!arrow.containsPoint(Point(1, 1)) && !arrow.containsPoint(Point(7, 1)));
    assert(!arrow.containsPoint(Point(4, 7)) && !arrow.containsPoint(Point(-1, 5)));

    // The side from the last corner to the first is one like the others.
    arrow.points = [Point(0, 0), Point(8, 3), Point(0, 6)];
    assert(arrow.containsPoint(Point(1, 1)) && !arrow.containsPoint(Point(-1, 1)));

    // Two squares, one in the other and drawn in one go: a frame.
    arrow.points = [Point(0, 0), Point(9, 0), Point(9, 9), Point(0, 9), Point(0, 0),
                    Point(3, 3), Point(6, 3), Point(6, 6), Point(3, 6), Point(3, 3)];
    assert(arrow.containsPoint(Point(1.5f, 4)) && !arrow.containsPoint(Point(4.5f, 4)));

    arrow.points = null;
    assert(!arrow.containsPoint(Point(0, 0)));
}

unittest
{
    // In markup.
    static class Sign : Polygon
    {
        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Sign { points: ["0,6", "4,0", "8,6"], fill: "#ff0000" }`, "sign.juice", __LINE__));
        }
    }

    auto sign = new Sign;
    assert(sign.points == [Point(0, 6), Point(4, 0), Point(8, 6)]);
    assert((cast(SolidColorBrush) sign.fill).color == Color.rgb(1, 0, 0));
}
