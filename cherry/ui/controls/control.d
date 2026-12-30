module cherry.ui.controls.control;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.  This one imports the element
 * tree, the media package, Border and TextBlock; none of them imports a control.
 *
 * One thing is different here.  Window is a ContentControl and so a Control:
 * cherry.ui.window imports this module, and has a constructor of its own.  An
 * import from here back to it, or to cherry.ui.testing, which imports it, would
 * close the cycle -- from a unittest just the same, so the tests that need a
 * window are in control_test.d.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.platform.render : Color, DashStyle, DrawingContext, LineCap, Rect, Size;
import cherry.ui.controls.border : BorderProperties, paintBorder;
import cherry.ui.controls.textblock : TextProperties;
import cherry.ui.element;
import cherry.ui.event : RoutedEventArgs;
import cherry.ui.input : MouseButton, MouseEventArgs;
import cherry.ui.media.brush : SolidColorBrush;
import cherry.ui.media.pen : Pen;

/**
 * The base of the things a user works with: something with a surface of its
 * own -- a fill, a border, room kept clear inside it -- around whatever it
 * contains.
 *
 * **It draws itself today, and that is the part that will go.** In WPF a
 * Control has no appearance at all: it has a Template, and the theme puts a
 * Border and a ContentPresenter inside it.  Until templates exist somebody has
 * to paint, and it is cheaper and clearer for the control to do it than to
 * invent half a template: it has the properties of a Border and paints with
 * Border's own code.  When templates arrive, onRender here goes away and these
 * same properties get bound to a Border inside the default template -- the
 * properties are the part that stays.
 *
 * **It has a font and a colour for text, and writes nothing.** They are for the
 * text in it: what is set here is inherited by whatever the control contains, so
 * `button.foreground` colours the label of the button and `window.fontSize` is
 * the size of everything in the window.  See TextProperties.
 */
class Control : Element
{
    shared static this()
    {
        // Where the content goes in the room there is, and so nothing about how
        // much of it is asked for.  Stretched, which leaves it all to the
        // content: a window gives the panel in it the whole of itself.
        PropertyMetadata acrossMeta;
        acrossMeta.defaultValue = Value(HorizontalAlignment.stretch);
        acrossMeta.affectsArrange = true;

        PropertyMetadata downMeta;
        downMeta.defaultValue = Value(VerticalAlignment.stretch);
        downMeta.affectsArrange = true;

        horizontalContentAlignmentProperty = Property.register("horizontalContentAlignment",
            getRtti!HorizontalAlignment(), getRtti!Control(), acrossMeta);
        verticalContentAlignmentProperty = Property.register("verticalContentAlignment",
            getRtti!VerticalAlignment(), getRtti!Control(), downMeta);

        // What a control is for: being used.  Element says no because most of
        // the tree is structure and a Tab stopping on every panel would be a
        // Tab nobody could use; from here down the answer is yes, which is
        // exactly the division WPF draws between UIElement and Control.
        PropertyMetadata focusableMeta;
        focusableMeta.defaultValue = Value(true);

        focusableProperty.overrideMetadata(getRtti!Control(), focusableMeta);

        // Unset means the plain ring, made per element when it is first needed
        // -- the same rule as the brushes of the border, and forced by the same
        // thing: a Pen is a CherryObject and a module constructor cannot build
        // one.
        PropertyMetadata penMeta;
        penMeta.defaultValue = Value.init;
        penMeta.affectsRender = true;

        focusPenProperty = Property.register("focusPen",
            getRtti!Pen(), getRtti!Control(), penMeta);
    }

    static immutable(Property) horizontalContentAlignmentProperty;
    static immutable(Property) verticalContentAlignmentProperty;
    static immutable(Property) focusPenProperty;

    mixin BorderProperties;
    mixin TextProperties;

   /**
    * What the ring showing the keyboard is drawn with, or unset for the plain
    * one.  It is there while isFocusVisible is true.
    *
    * The knob a theme reaches for -- and the reason Pen is an object with
    * properties rather than only the struct the drawing model takes.  Unset is
    * not "no ring": it means the default, a hairline of dots inside the border.
    * A pen with no brush is how to ask for no ring at all.
    */
    @property Pen focusPen() const
    {
        auto value = getValue(focusPenProperty);
        return value.empty ? null : value.get!Pen;
    }

    /// ditto
    @property void focusPen(Pen value)
    {
        setValue(focusPenProperty, Value(value));
    }

   /**
    * Where the content goes in the room inside the border and the padding.
    *
    * Stretched, it is given all of that room.  Otherwise it is given as much as
    * it asked for, at the side named or in the middle.  What it does with what
    * it is given is still up to its own horizontalAlignment and
    * verticalAlignment, which for most things means filling it.
    *
    * It is the control that says this and not the content, so that a theme can
    * put the content of every button in the middle without knowing what it is.
    */
    @property HorizontalAlignment horizontalContentAlignment() const
    {
        return getValue(horizontalContentAlignmentProperty).get!HorizontalAlignment;
    }

    /// ditto
    @property void horizontalContentAlignment(HorizontalAlignment value)
    {
        setValue(horizontalContentAlignmentProperty, Value(value));
    }

    /// ditto
    @property VerticalAlignment verticalContentAlignment() const
    {
        return getValue(verticalContentAlignmentProperty).get!VerticalAlignment;
    }

    /// ditto
    @property void verticalContentAlignment(VerticalAlignment value)
    {
        setValue(verticalContentAlignmentProperty, Value(value));
    }

protected:
   /**
    * Offers the content what is left after the border and the padding, and
    * asks for that much back plus the two of them.
    *
    * Here and not in ContentControl, although a Control keeps no children
    * itself: whatever a derived one keeps, this is where it goes -- in a single
    * cell inside the border and the padding, which is what a control is until a
    * template gives it a shape.
    */
    override Size measureOverride(Size availableSize)
    {
        immutable inset = contentInset;

        immutable inner = Size(atLeastZero(availableSize.width - inset.horizontal),
                               atLeastZero(availableSize.height - inset.vertical));

        Size content;
        auto view = logicalChildren;

        foreach (i; 0 .. view.length)
        {
            auto child = view[i];
            child.measure(inner);

            immutable wanted = child.desiredSize;
            if (wanted.width > content.width)
                content.width = wanted.width;
            if (wanted.height > content.height)
                content.height = wanted.height;
        }

        return Size(content.width + inset.horizontal, content.height + inset.vertical);
    }

    /// Places the content inside the border and the padding, where the content
    /// alignment has it.
    override Size arrangeOverride(Size finalSize)
    {
        immutable inset = contentInset;

        immutable inner = Rect(inset.left, inset.top,
                               atLeastZero(finalSize.width - inset.horizontal),
                               atLeastZero(finalSize.height - inset.vertical));

        immutable across = horizontalContentAlignment;
        immutable down = verticalContentAlignment;

        auto view = logicalChildren;

        foreach (i; 0 .. view.length)
        {
            auto child = view[i];
            immutable wanted = child.desiredSize;
            Rect place = inner;

            if (across != HorizontalAlignment.stretch && wanted.width < inner.width)
            {
                immutable spare = inner.width - wanted.width;
                place.width = wanted.width;
                place.x += across == HorizontalAlignment.left ? 0
                         : across == HorizontalAlignment.right ? spare : spare / 2;
            }

            if (down != VerticalAlignment.stretch && wanted.height < inner.height)
            {
                immutable spare = inner.height - wanted.height;
                place.height = wanted.height;
                place.y += down == VerticalAlignment.top ? 0
                         : down == VerticalAlignment.bottom ? spare : spare / 2;
            }

            child.arrange(place);
        }

        return finalSize;
    }

   /**
    * Paints the surface of the control, as a Border would, and the ring for the
    * keyboard over it.
    */
    override void onRender(DrawingContext context)
    {
        paintBorder(context, Size(actualWidth, actualHeight),
                    background, borderBrush, borderThickness, cornerRadius);

        // A mark on top of the control rather than a part of it.
        if (isFocusVisible)
            renderFocusVisual(context);
    }

   /**
    * Draws the ring that says the keyboard is here, inside the border.
    *
    * Its own method rather than part of onRender, because a control that draws
    * something else entirely still wants this and should not have to reproduce
    * it -- and because when templates arrive this is the piece that becomes an
    * adorner rather than moving into one.
    *
    * Inside the border and inset by one, which is where every toolkit puts it:
    * a ring on the border itself reads as part of the border, and a ring
    * outside the control belongs to the layout of whatever is next to it.
    */
    void renderFocusVisual(DrawingContext context)
    {
        auto pen = focusPen;
        if (pen is null)
            pen = defaultFocusPen();

        auto stroke = pen.stroke;
        if (stroke.paint is null || !(stroke.thickness > 0))
            return;

        immutable border = borderThickness;
        immutable half = stroke.thickness / 2;
        immutable inset = 1 + half;

        immutable ring = Rect(border.left + inset, border.top + inset,
                              actualWidth - border.horizontal - inset * 2,
                              actualHeight - border.vertical - inset * 2);
        if (ring.empty)
            return;

        immutable radius = cornerRadius;

        if (radius > 0)
        {
            immutable inner = atLeastZero(radius - border.left - inset);
            context.drawRoundedRectangle(ring, inner, inner, stroke);
        }
        else
        {
            context.drawRectangle(ring, stroke);
        }
    }

   /**
    * A click puts the keyboard here.
    *
    * Not marked handled: taking the focus is not dealing with the press, and a
    * control that also wants to act on it -- every button -- calls super first
    * and then does so.  That ordering is why the hooks are documented as
    * "override and call super first".
    *
    * Not marked handled also means that the press goes on up, to a control this
    * one may be the content of.  That one leaves the keyboard where it is: a
    * click belongs to the innermost control that can take it.
    */
    override void handleMouseDown(RoutedEventArgs args)
    {
        super.handleMouseDown(args);

        auto mouse = cast(MouseEventArgs) args;
        if (mouse is null || mouse.button != MouseButton.left)
            return;

        for (auto e = args.originalSource; e !is null && e !is this; e = e.above)
            if (e.focusable)
                return;

        if (focusable && !isFocused)
            focus();
    }

private:
   /*
    * The ring nobody chose: a hairline of black dots.
    *
    * Made once per control and kept, for the reason every brush in the example
    * is: a Pen is an object with properties, and one per frame would be one
    * per frame.  It cannot be shared between controls through a static either
    * -- a CherryObject binds to the dispatcher of the thread that built it.
    *
    * The square dash cap is load-bearing: a dot is a dash of zero length, so a
    * dotted line with flat caps draws nothing at all.  See DashStyle.
    */
    Pen defaultFocusPen()
    {
        if (_defaultFocusPen is null)
        {
            _defaultFocusPen = new Pen(new SolidColorBrush(Color.black), 1);
            _defaultFocusPen.dashStyle = DashStyle.dot;
            _defaultFocusPen.dashCap = LineCap.square;
        }

        return _defaultFocusPen;
    }

    Pen _defaultFocusPen;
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

unittest
{
    // The properties of a border, a set of its own, and what they draw is what
    // a Border draws.
    import cherry.platform.render : RecordingContext, Thickness;
    import cherry.ui.controls.border : Border;

    static assert(!__traits(isSame, Control.backgroundProperty, Border.backgroundProperty));
    assert(Control.backgroundProperty !is Border.backgroundProperty);

    static RecordingContext paint(T)()
    {
        auto surface = new T;
        surface.background = new SolidColorBrush(Color.white);
        surface.borderBrush = new SolidColorBrush(Color.black);
        surface.borderThickness = Thickness(2);
        surface.cornerRadius = 5;

        surface.measure(Size(100, 50));
        surface.arrange(Rect(0, 0, 100, 50));

        auto context = new RecordingContext;
        surface.renderSubtree(context);
        return context;
    }

    auto control = paint!Control();
    auto border = paint!Border();

    assert(control.entries.length == 2 && border.entries.length == 2);

    foreach (i, entry; control.entries)
    {
        assert(entry.kind == border.entries[i].kind);
        assert(entry.rect == border.entries[i].rect);
        assert(entry.radiusX == border.entries[i].radiusX);
        assert(entry.color == border.entries[i].color);
    }
}

unittest
{
    // A control takes the keyboard where a plain element does not.
    auto control = new Control;
    assert(control.focusable, "which is most of what being a control means");
    assert(control.isTabStop);

    auto plain = new Element;
    assert(!plain.focusable, "and structure still does not");
}
