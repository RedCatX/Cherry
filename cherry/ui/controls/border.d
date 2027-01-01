module cherry.ui.controls.border;

/*
 * This module must not import control.d, content.d or the window, not even from
 * a unittest.
 *
 * Every control imports it for its own border, and both sides have a module
 * constructor: an import from here back to one of them would put the two into
 * one cycle, and D aborts such a binary before main() -- stackpanel.d's banner
 * has the whole story.  The tests that need a control are in control_test.d.
 */

import cherry.core.juice.convert : juiceContent;
import cherry.core.property : Property, PropertyMetadata;
import cherry.core.rtti : getRtti;
import cherry.core.value;
import cherry.platform.render : DashStyle, DrawingContext, LineCap, Point, Rect, Size, SolidPaint,
                                Stroke, Thickness;
import cherry.ui.element;
import cherry.ui.media.brush : Brush;

/**
 * What a surface with a border around it looks like, and the room kept clear
 * inside it.
 *
 * `mixin BorderProperties;` gives a class the properties and their accessors:
 * Border, which is that surface, and Control, which has one until a template
 * gives it another shape.
 *
 * **Each class has a set of its own**, unlike the ones of TextProperties:
 * `Control.backgroundProperty` is not `Border.backgroundProperty`.  A colour of
 * text is handed down the tree and has to be the same property at both ends of
 * the way; a background stays where it was put.
 */
mixin template BorderProperties()
{
    import cherry.core.property : Property, PropertyMetadata;
    import cherry.core.rtti : getRtti;
    import cherry.core.value : Value;
    import cherry.platform.render : Thickness;
    import cherry.ui.controls.border : isUsableRadius;
    import cherry.ui.media.brush : Brush;

    shared static this()
    {
        alias This = typeof(this);

        // Unset rather than a transparent brush, and that is forced rather than
        // chosen: a brush is a CherryObject, a CherryObject binds to its
        // thread's dispatcher when it is built, and a module constructor is far
        // too early to raise one.  Unset means "do not paint this", which is
        // also the more useful default -- an unpainted surface lets what is
        // behind it show, and costs nothing to draw.
        PropertyMetadata brushMeta;
        brushMeta.defaultValue = Value.init;
        brushMeta.affectsRender = true;

        backgroundProperty = Property.register("background",
            getRtti!Brush(), getRtti!This(), brushMeta);
        borderBrushProperty = Property.register("borderBrush",
            getRtti!Brush(), getRtti!This(), brushMeta);

        // Both of these take room away from the content, so both are a measure:
        // a border drawn over its own content would be a border nobody could
        // put anything next to.
        PropertyMetadata paddingMeta;
        paddingMeta.defaultValue = Value(Thickness.init);
        paddingMeta.affectsMeasure = true;

        paddingProperty = Property.register("padding",
            getRtti!Thickness(), getRtti!This(), paddingMeta);

        // And the border is seen as well.  A surface of a set size is as big
        // with a thicker one as it was, so the layout alone redraws nothing.
        PropertyMetadata thicknessMeta = paddingMeta;
        thicknessMeta.affectsRender = true;

        borderThicknessProperty = Property.register("borderThickness",
            getRtti!Thickness(), getRtti!This(), thicknessMeta);

        // The corners change nothing about how much room anything needs.
        PropertyMetadata radiusMeta;
        radiusMeta.defaultValue = Value(0.0f);
        radiusMeta.affectsRender = true;

        cornerRadiusProperty = Property.register("cornerRadius",
            getRtti!float(), getRtti!This(), radiusMeta, &isUsableRadius);
    }

    static immutable(Property) backgroundProperty;
    static immutable(Property) borderBrushProperty;
    static immutable(Property) borderThicknessProperty;
    static immutable(Property) paddingProperty;
    static immutable(Property) cornerRadiusProperty;

   /**
    * What fills the room inside the border, or null for nothing.
    *
    * Null is not the same as a transparent brush and the difference shows in
    * two places: nothing is drawn at all, and -- once a panel with no
    * background stops catching clicks -- nothing is hit either.
    *
    * It ends where the border begins, so a border that lets something through
    * shows what is behind the whole surface and not the fill.
    */
    @property Brush background() const
    {
        auto value = getValue(backgroundProperty);
        return value.empty ? null : value.get!Brush;
    }

    /// ditto
    @property void background(Brush value)
    {
        setValue(backgroundProperty, Value(value));
    }

    /// What the border is drawn with, or null for no border however thick.
    @property Brush borderBrush() const
    {
        auto value = getValue(borderBrushProperty);
        return value.empty ? null : value.get!Brush;
    }

    /// ditto
    @property void borderBrush(Brush value)
    {
        setValue(borderBrushProperty, Value(value));
    }

   /**
    * How thick the border is on each side.
    *
    * It takes that room whether or not there is a brush to draw it with, so
    * that one which comes and goes moves nothing.
    */
    @property Thickness borderThickness() const
    {
        return getValue(borderThicknessProperty).get!Thickness;
    }

    /// ditto
    @property void borderThickness(Thickness value)
    {
        setValue(borderThicknessProperty, Value(value));
    }

    /// Room kept clear between the border and the content.
    @property Thickness padding() const
    {
        return getValue(paddingProperty).get!Thickness;
    }

    /// ditto
    @property void padding(Thickness value)
    {
        setValue(paddingProperty, Value(value));
    }

   /**
    * How far the corners are cut, as a radius in device-independent units.
    *
    * It is the radius of the outer edge, with a border and without.  WPF counts
    * it along the middle of the border, so a corner copied from there is half
    * the thickness smaller here.
    *
    * More than half of the shorter side makes no difference: the ends are round
    * then, whatever the size, as those of a pill.
    *
    * One number, so all four corners match and they are round rather than
    * elliptical.  A border with sides of different thickness has square ones
    * whatever this says.  Both are for want of a shape made of more than one
    * figure, which the drawing model does not have yet.
    */
    @property float cornerRadius() const
    {
        return getValue(cornerRadiusProperty).get!float;
    }

    /// ditto
    @property void cornerRadius(float value)
    {
        setValue(cornerRadiusProperty, Value(value));
    }

   /**
    * What the border and the padding take out of the surface before the content
    * sees any of it.
    */
    @property Thickness contentInset() const
    {
        immutable border = borderThickness;
        immutable inner = padding;

        return Thickness(border.left + inner.left, border.top + inner.top,
                         border.right + inner.right, border.bottom + inner.bottom);
    }
}

/**
 * A surface with a border around it, and one element inside.
 *
 * It is what everything with a background and a frame is made of: a card on a
 * page, and the visible part of a control once templates say what that is.
 *
 * In markup the child is written right into it:
 * ---
 * Border {
 *     background: "#ffffff",
 *     borderBrush: "#c0c0c0",
 *     borderThickness: "1",
 *     cornerRadius: 4,
 *     padding: "12,5",
 *     TextBlock { text: "Hello" }
 * }
 * ---
 *
 * **Not a Control.**  It takes no keyboard, has no font and is nothing to work
 * with; a Tab stops at what is inside it.
 */
@juiceContent("child")
class Border : Element
{
    mixin BorderProperties;

    shared static this()
    {
        PropertyMetadata dashMeta;
        dashMeta.defaultValue = Value(DashStyle.solid);
        dashMeta.affectsRender = true;

        borderDashProperty = Property.register("borderDash",
            getRtti!DashStyle(), getRtti!Border(), dashMeta);
    }

    static immutable(Property) borderDashProperty;

   /**
    * How the border is broken up along its length, like the dotted frame around what has
    * the keyboard:
    * ---
    * Border { borderBrush: "#000000", borderThickness: 1, borderDash: "dot" }
    * ---
    *
    * Dots are as long as the border is thick and dashes three times that, with a gap of
    * one thickness after each.  What is behind the surface shows there, and not the
    * background, which ends where the border begins.
    *
    * Dots of a single pixel want square corners.  Past a round one they no longer fall on
    * whole pixels and run together into a grey line.
    *
    * It is for this class only.  The border of a control is drawn by its template, and
    * that says what it is made of.
    */
    @property DashStyle borderDash() const
    {
        return getValue(borderDashProperty).get!DashStyle;
    }

    /// ditto
    @property void borderDash(DashStyle value)
    {
        setValue(borderDashProperty, Value(value));
    }

   /**
    * The element inside, or null for none.  Assigning one replaces the one that
    * was there, and `detach()` on it leaves the border empty.
    *
    * Throws: ElementParentException when the element already has a parent, or
    * when it is this border or one it is inside of.  What was in the border then
    * stays where it is.
    */
    final @property inout(Element) child() inout pure nothrow @safe @nogc
    {
        return _child.element;
    }

    /// ditto
    final @property void child(Element value)
    {
        replaceChild(_child, value);
    }

    /// The child as the tree sees it; see Element.logicalChildren.
    override @property ChildrenView logicalChildren()
    {
        return _child.view;
    }

    /// ditto
    override @property size_t childCount() const pure nothrow @nogc
    {
        return _child.count;
    }

protected:
    override void detachChild(Element child)
    {
        assert(child is this.child);
        this.child = null;
    }

    /// Asks for what the child wants and the border and the padding around it.
    override Size measureOverride(Size availableSize)
    {
        immutable inset = contentInset;
        auto inside = child;

        if (inside is null)
            return Size(inset.horizontal, inset.vertical);

        inside.measure(Size(atLeastZero(availableSize.width - inset.horizontal),
                            atLeastZero(availableSize.height - inset.vertical)));

        immutable wanted = inside.desiredSize;
        return Size(wanted.width + inset.horizontal, wanted.height + inset.vertical);
    }

   /**
    * Gives the child all the room inside the border and the padding.  Where it
    * is in that room is up to its own alignment.
    */
    override Size arrangeOverride(Size finalSize)
    {
        if (auto inside = child)
        {
            immutable inset = contentInset;

            inside.arrange(Rect(inset.left, inset.top,
                                atLeastZero(finalSize.width - inset.horizontal),
                                atLeastZero(finalSize.height - inset.vertical)));
        }

        return finalSize;
    }

    override void onRender(DrawingContext context)
    {
        paintBorder(context, Size(actualWidth, actualHeight),
                    background, borderBrush, borderThickness, cornerRadius, borderDash);
    }

private:
    OnlyChild _child;
}

/**
 * Paints a surface of the given size: the fill, and the border around it.
 *
 * The fill goes to the inner edge of the border and not under it.  Under one
 * that lets something through, as the borders of Windows 11 do, it would give
 * the border another colour.
 *
 * The border is **filled, not stroked**, whenever its sides differ -- and that
 * is not a shortcut.  A stroke is one width by definition, so it cannot express
 * a heavier bottom than top; and a stroke straddles the line it is given,
 * putting half its width outside the rectangle and therefore outside the room
 * the layout granted.  Four filled bands sit exactly where they are told.  They
 * have no corners to round, and so the fill between them has none either.  Only where
 * it is broken up each of them is a line along its middle, as long as the band.
 *
 * A border of one thickness is a stroke, pulled in by half its width so that it
 * lands inside the surface.  The radius follows it in, and the fill further in
 * still, since the radius given is the one of the outer edge.
 *
 * Where both are of one colour they are one shape.  Apart, each of them covers the
 * pixels between them in part only, and along a round corner what is behind would be
 * seen there as a fine line.  Not so with gaps in the border, which are there to be seen.
 */
package void paintBorder(DrawingContext context, Size size, Brush background,
                         Brush borderBrush, Thickness border, float radius,
                         DashStyle dash = DashStyle.solid)
{
    if (!(size.width > 0) || !(size.height > 0))
        return;

    // Two corners cannot take more than there is between them.
    immutable most = (size.width < size.height ? size.width : size.height) / 2;
    if (radius > most)
        radius = most;

    immutable even = border.left == border.top && border.top == border.right
                     && border.right == border.bottom;

    if (background !is null)
    {
        immutable inside = Rect(border.left, border.top, size.width - border.horizontal,
                                size.height - border.vertical);
        immutable corner = even ? atLeastZero(radius - border.left) : 0;

        if (corner > 0 && !inside.empty && dash == DashStyle.solid
            && isOneColor(background, borderBrush))
        {
            context.fillRoundedRectangle(Rect(0, 0, size.width, size.height),
                                         radius, radius, background);
            return;
        }

        if (!inside.empty)
        {
            if (corner > 0)
                context.fillRoundedRectangle(inside, corner, corner, background);
            else
                context.fillRectangle(inside, background);
        }
    }

    if (borderBrush is null)
        return;

    if (even)
    {
        immutable width = border.left;
        immutable half = width / 2;
        immutable line = Rect(half, half, size.width - width, size.height - width);

        if (!(width > 0) || line.empty)
            return;

        immutable corner = atLeastZero(radius - half);

        if (corner > 0)
            context.drawRoundedRectangle(line, corner, corner, strokeOf(borderBrush, width, dash));
        else
            context.drawRectangle(line, strokeOf(borderBrush, width, dash));

        return;
    }

    void paintBand(Rect band, bool isAcross)
    {
        immutable length = isAcross ? band.width : band.height;
        immutable width = isAcross ? band.height : band.width;
        immutable half = width / 2;

        if (!(width > 0) || !(length > 0))
            return;

        // The caps at its ends are in the band as well, which so has room for one dot
        // at least.
        if (dash == DashStyle.solid || length <= width)
            context.fillRectangle(band, borderBrush);
        else if (isAcross)
            context.drawLine(Point(band.x + half, band.y + half), Point(band.right - half, band.y + half),
                             strokeOf(borderBrush, width, dash));
        else
            context.drawLine(Point(band.x + half, band.y + half), Point(band.x + half, band.bottom - half),
                             strokeOf(borderBrush, width, dash));
    }

    // Top and bottom run the full width; the sides fill what is left between
    // them, so no band overlaps another.
    immutable middle = atLeastZero(size.height - border.vertical);

    paintBand(Rect(0, 0, size.width, border.top), true);
    paintBand(Rect(0, size.height - border.bottom, size.width, border.bottom), true);
    paintBand(Rect(0, border.top, border.left, middle), false);
    paintBand(Rect(size.width - border.right, border.top, border.right, middle), false);
}

/*
 * A line for a border.  The caps are what a dot consists of, see DashStyle, and they
 * take half a thickness off the gaps at either side.
 */
private Stroke strokeOf(Brush brush, float width, DashStyle dash)
{
    auto stroke = Stroke(brush, width);

    if (dash != DashStyle.solid)
    {
        stroke.dashStyle = dash;
        stroke.startCap = stroke.dashCap = stroke.endCap = LineCap.square;
    }

    return stroke;
}

private bool isOneColor(Brush one, Brush other)
{
    auto a = cast(SolidPaint) one, b = cast(SolidPaint) other;
    return a !is null && b !is null && a.color == b.color;
}

/*
 * A radius is a length: zero is square, and neither a negative, an infinity nor
 * a NaN is a corner.  Refused at the assignment so that the fault names itself
 * rather than arriving as a shape Direct2D declines to draw.
 */
package bool isUsableRadius(const(Value) value)
{
    immutable radius = value.get!float;
    return radius >= 0 && radius < float.infinity;
}

/*
 * A length a subtraction may have driven below zero.  element.d has the same
 * helper and keeps it module-private, which is the rule this package inherits:
 * a control does not reach into the machinery, it repeats the one line.
 */
private float atLeastZero(float value) pure nothrow @nogc
{
    return value > 0 ? value : 0;
}

version (unittest)
{
    import cherry.core.juice.compiler : JuiceCompiler;
    import cherry.platform.render : Color, Point, RecordingContext;
    import cherry.ui.media.brush : LinearGradientBrush, SolidColorBrush;

    import std.exception : assertThrown;

    /// Lays a border out and gives back what it drew.
    private RecordingContext paint(Border border, float w, float h)
    {
        border.measure(Size(w, h));
        border.arrange(Rect(0, 0, w, h));

        auto context = new RecordingContext;
        border.renderSubtree(context);
        return context;
    }

    private alias Kind = RecordingContext.Kind;
}

unittest
{
    // Nothing to paint with means nothing painted -- not a transparent fill,
    // and not a border of no colour.
    auto border = new Border;
    border.borderThickness = Thickness(4);
    border.cornerRadius = 6;

    assert(paint(border, 100, 50).entries.length == 0, "no brushes, no marks");

    // The fill leaves the border its room even so: one that comes and goes
    // moves nothing.
    border.background = new SolidColorBrush(Color.white);
    auto filled = paint(border, 100, 50);

    assert(filled.entries.length == 1, "the fill, and still no border");
    assert(filled.entries[0].kind == Kind.fillRoundedRectangle);
    assert(filled.entries[0].rect == Rect(4, 4, 92, 42));
    assert(filled.entries[0].radiusX == 2 && filled.entries[0].radiusY == 2);

    // With no border the fill has the whole of it, corners and all.
    border.borderThickness = Thickness(0);
    auto bare = paint(border, 100, 50);

    assert(bare.entries[0].rect == Rect(0, 0, 100, 50));
    assert(bare.entries[0].radiusX == 6);

    // Too much of a radius makes round ends, not an ellipse.
    border.cornerRadius = 60;
    assert(paint(border, 100, 50).entries[0].radiusX == 25);
    assert(paint(border, 4, 50).entries[0].radiusY == 2);

    border.cornerRadius = 0;
    assert(paint(border, 100, 50).entries[0].kind == Kind.fillRectangle);
}

unittest
{
    // A border of one thickness keeps its corners, so it is stroked -- pulled
    // in by half its width so that it lands inside the surface rather than
    // straddling the edge and spilling out of the slot the layout gave it.
    auto border = new Border;
    border.borderBrush = new SolidColorBrush(Color.black);
    border.borderThickness = Thickness(4);

    auto context = paint(border, 100, 50);
    assert(context.entries.length == 1);

    auto entry = context.entries[0];
    assert(entry.kind == Kind.drawRectangle);
    assert(entry.stroke.thickness == 4);
    assert(entry.rect == Rect(2, 2, 96, 46), "in by half, so the stroke ends at the edge");

    // With a radius it is the rounded stroke instead, and the radius follows
    // the line inwards, because the one given describes the outer edge.
    border.cornerRadius = 6;
    auto rounded = paint(border, 100, 50);

    assert(rounded.entries[0].kind == Kind.drawRoundedRectangle);
    assert(rounded.entries[0].radiusX == 4 && rounded.entries[0].radiusY == 4);

    // Where there is no room for the thickness nothing is drawn inside out.
    auto narrow = new RecordingContext;
    paintBorder(narrow, Size(4, 50), border.borderBrush, border.borderBrush, Thickness(4), 0);
    assert(narrow.entries.length == 0);
}

unittest
{
    // A border in the colour of the fill is no border to be seen, and nothing is to be seen
    // between the two either.
    auto border = new Border;
    border.background = new SolidColorBrush(Color.rgb(0, 0, 1));
    border.borderBrush = new SolidColorBrush(Color.rgb(0, 0, 1));
    border.borderThickness = Thickness(1);
    border.cornerRadius = 10;

    auto round = paint(border, 20, 20);
    assert(round.entries.length == 1 && round.entries[0].kind == Kind.fillRoundedRectangle);
    assert(round.entries[0].rect == Rect(0, 0, 20, 20) && round.entries[0].radiusX == 10);

    // Without round corners the two meet at whole pixels, and with two colours or a ramp
    // there are two things to be seen.
    border.cornerRadius = 0;
    assert(paint(border, 20, 20).entries.length == 2);
    border.cornerRadius = 10;
    border.borderBrush = new SolidColorBrush(Color.black);
    assert(paint(border, 20, 20).entries.length == 2);

    auto ramp = new LinearGradientBrush(Color.white, Color.black);
    border.background = ramp;
    border.borderBrush = ramp;
    assert(paint(border, 20, 20).entries.length == 2);
}

unittest
{
    // A border that differs from side to side cannot be a stroke -- a stroke is
    // one width -- so it is four bands, and the corners go with it.
    auto border = new Border;
    border.background = new SolidColorBrush(Color.white);
    border.borderBrush = new SolidColorBrush(Color.black);
    border.borderThickness = Thickness(1, 2, 3, 4);
    border.cornerRadius = 8;

    auto context = paint(border, 100, 50);
    assert(context.entries.length == 5, "the fill, top, bottom, left, right");

    foreach (entry; context.entries)
        assert(entry.kind == Kind.fillRectangle,
               "filled, so that every band sits exactly where it was put");

    assert(context.entries[0].rect == Rect(1, 2, 96, 44), "the fill is between them");
    assert(context.entries[1].rect == Rect(0, 0, 100, 2), "the top runs the full width");
    assert(context.entries[2].rect == Rect(0, 46, 100, 4), "and so does the bottom");
    assert(context.entries[3].rect == Rect(0, 2, 1, 44), "the sides fill between them");
    assert(context.entries[4].rect == Rect(97, 2, 3, 44));

    // A side of no thickness draws nothing at all.
    border.background = null;
    border.borderThickness = Thickness(0, 2, 0, 0);
    auto oneSided = paint(border, 100, 50);
    assert(oneSided.entries.length == 1 && oneSided.entries[0].rect == Rect(0, 0, 100, 2));
}

unittest
{
    // A border with gaps is a stroke with square caps, or there would be no dots to see.
    auto border = new Border;
    border.borderBrush = new SolidColorBrush(Color.black);
    border.borderThickness = Thickness(2);
    assert(paint(border, 100, 50).entries[0].stroke.hasPlainShape);

    border.borderDash = DashStyle.dot;
    auto dotted = paint(border, 100, 50);
    assert(dotted.entries.length == 1 && dotted.entries[0].kind == Kind.drawRectangle);
    assert(dotted.entries[0].rect == Rect(1, 1, 98, 48));
    assert(dotted.entries[0].stroke.dashStyle == DashStyle.dot);
    assert(dotted.entries[0].stroke.dashCap == LineCap.square);

    border.cornerRadius = 6;
    auto rounded = paint(border, 100, 50);
    assert(rounded.entries[0].kind == Kind.drawRoundedRectangle);
    assert(rounded.entries[0].stroke.dashStyle == DashStyle.dot);

    // The gaps are to be seen in the colour of the fill as well, so the two stay apart.
    border.background = new SolidColorBrush(Color.black);
    auto black = paint(border, 100, 50);
    assert(black.entries.length == 2 && black.entries[0].rect == Rect(2, 2, 96, 46));
    assert(black.entries[1].stroke.dashStyle == DashStyle.dot);
}

unittest
{
    // With sides of their own each is a line, caps and all in the room of its band.
    auto border = new Border;
    border.borderBrush = new SolidColorBrush(Color.black);
    border.borderThickness = Thickness(1, 2, 3, 4);
    border.borderDash = DashStyle.dash;

    auto context = paint(border, 100, 50);
    assert(context.entries.length == 4);

    static immutable Point[2][4] ends = [[Point(1, 1), Point(99, 1)], [Point(2, 48), Point(98, 48)],
                                         [Point(0.5f, 2.5f), Point(0.5f, 45.5f)],
                                         [Point(98.5f, 3.5f), Point(98.5f, 44.5f)]];

    foreach (i, width; [2, 4, 1, 3])
    {
        auto entry = context.entries[i];
        assert(entry.kind == Kind.line && entry.from == ends[i][0] && entry.to == ends[i][1]);
        assert(entry.stroke.thickness == width && entry.stroke.dashStyle == DashStyle.dash);
        assert(entry.stroke.startCap == LineCap.square && entry.stroke.endCap == LineCap.square);
    }

    // One side is a dotted line, and as much of one as there is room for.
    border.borderThickness = Thickness(0, 0, 0, 4);
    border.borderDash = DashStyle.dot;
    assert(paint(border, 100, 50).entries.length == 1);

    auto narrow = paint(border, 3, 50);
    assert(narrow.entries.length == 1 && narrow.entries[0].kind == Kind.fillRectangle);
    assert(narrow.entries[0].rect == Rect(0, 46, 3, 4));
}

unittest
{
    // A radius is a length, and the refusal leaves what was there alone.
    auto border = new Border;

    border.cornerRadius = 4;
    assert(border.cornerRadius == 4);

    assertThrown(border.setValue(Border.cornerRadiusProperty, Value(-1.0f)));
    assertThrown(border.setValue(Border.cornerRadiusProperty, Value(float.infinity)));
    assertThrown(border.setValue(Border.cornerRadiusProperty, Value(float.nan)));
    assert(border.cornerRadius == 4);
}

unittest
{
    // What has changed is drawn anew, and that goes for the thickness of a border
    // that stays as big as it was.
    auto border = new Border;
    border.borderBrush = new SolidColorBrush(Color.black);
    border.measure(Size(100, 50));
    border.arrange(Rect(0, 0, 100, 50));

    border.updateLayout();
    assert(border.isMeasureValid && border.isVisualValid);

    border.cornerRadius = 4;
    assert(border.isMeasureValid && !border.isVisualValid, "a corner takes no room");
    border.updateLayout();

    border.borderDash = DashStyle.dot;
    assert(border.isMeasureValid && !border.isVisualValid, "and neither does a gap");
    border.updateLayout();

    border.background = new SolidColorBrush(Color.white);
    assert(border.isMeasureValid && !border.isVisualValid);
    border.updateLayout();

    border.padding = Thickness(5);
    assert(!border.isMeasureValid && border.isVisualValid, "room, and nothing to see");
    border.updateLayout();

    border.borderThickness = Thickness(2);
    assert(!border.isMeasureValid && !border.isVisualValid);
}

unittest
{
    // One child, inside the border and the padding, with all the room there is.
    auto border = new Border;
    border.borderThickness = Thickness(2);
    border.padding = Thickness(10, 5);

    border.measure(Size(500, 400));
    assert(border.desiredSize == Size(24, 14), "empty, it is its own edges");

    auto box = new Element;
    box.width = 40;
    box.height = 20;
    box.horizontalAlignment = HorizontalAlignment.left;
    box.verticalAlignment = VerticalAlignment.top;
    border.child = box;

    assert(border.child is box && box.parent is border);
    assert(border.childCount == 1 && border.childAt(0) is box);

    border.measure(Size(500, 400));
    assert(border.desiredSize == Size(64, 34));

    border.arrange(Rect(0, 0, 500, 400));
    assert(box.arrangedRect == Rect(12, 7, 40, 20));
    assert(border.hitTest(Point(20, 10)) is box);

    auto filling = new Element;
    border.child = filling;
    assert(box.parent is null, "the one that was there is free");
    border.measure(Size(500, 400));
    border.arrange(Rect(0, 0, 500, 400));
    assert(filling.arrangedRect == Rect(12, 7, 476, 386));

    // It takes what a container takes, and lets go of what asks to leave.
    auto inner = new Border;
    border.child = inner;
    assertThrown!ElementParentException(inner.child = border);
    assertThrown!ElementParentException(inner.child = inner);
    assert(inner.child is null && border.child is inner);

    inner.detach();
    assert(border.child is null && border.childCount == 0 && border.logicalChildren.empty);
}

unittest
{
    // Structure and not a control: the keyboard passes it by.
    auto border = new Border;
    assert(!border.focusable);
}

version (unittest)
{
    private static class Card : Border
    {
        Border inside;

        this()
        {
            mixin(JuiceCompiler.loadFromText(
                `Card {
                     background: "#ffffff",
                     borderThickness: "1,1,1,2",
                     padding: "12, 5",
                     Border => inside { cornerRadius: 3, borderBrush: @background, borderDash: "dot" }
                 }`,
                "t.juice", __LINE__));
        }
    }
}

unittest
{
    auto card = new Card;

    assert(card.child is card.inside);
    assert(card.borderThickness == Thickness(1, 1, 1, 2) && card.padding == Thickness(12, 5));
    assert(card.inside.cornerRadius == 3);
    assert(card.inside.borderBrush is card.background && card.background !is null);
    assert(card.inside.borderDash == DashStyle.dot && card.borderDash == DashStyle.solid);
}
