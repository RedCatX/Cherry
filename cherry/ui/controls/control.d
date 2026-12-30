module cherry.ui.controls.control;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.  This one imports the element
 * tree, the templates, the media package, Border and TextBlock; none of them
 * imports a control.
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
import cherry.ui.templates : Parts, Template;

/**
 * The base of the things a user works with: something with a surface of its
 * own -- a fill, a border, room kept clear inside it -- around whatever it
 * contains.
 *
 * **What it looks like is up to its template.** That is a description of the
 * elements to build it from, and it can be replaced: `template_` is a property,
 * and so a style can give it to every button of a window.  The control does not
 * know what it is made of.  The properties here are what the template takes from
 * it -- a fill, a border, the padding -- and a template need not take them all.
 *
 * Without one the control draws itself: the surface a Border would paint, with
 * the content inside it and a ring for the keyboard.  With one it draws nothing,
 * the ring included, for which a template has `isFocusVisible`.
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

        PropertyMetadata templateMeta;
        templateMeta.defaultValue = Value(cast(Template) null);
        templateMeta.affectsMeasure = true;
        templateMeta.onCoerceValue = &fittingTemplate;

        templateProperty = Property.register("template",
            getRtti!Template(), getRtti!Control(), templateMeta);
    }

    static immutable(Property) templateProperty;
    static immutable(Property) horizontalContentAlignmentProperty;
    static immutable(Property) verticalContentAlignmentProperty;
    static immutable(Property) focusPenProperty;

    mixin BorderProperties;
    mixin TextProperties;

   /**
    * What the control is built from, or null for one that draws itself.
    *
    * It has to be for the class of this control or for one above it.  The parts
    * are built when the control is next measured, in place of those there were.
    *
    * With an underscore because `template` is a keyword of D.
    */
    @property Template template_() const
    {
        return getValue(templateProperty).get!Template;
    }

    /// ditto
    @property void template_(Template value)
    {
        setValue(templateProperty, Value(value));
    }

   /**
    * Builds the control from its template now, if that has not been done yet.
    *
    * Laying the control out does the same.  This is for whoever wants to get at
    * a part before that.
    */
    final void applyTemplate()
    {
        auto wanted = template_;

        // Whoever hears of a part that comes or goes may ask for it again.
        if (_changesParts || wanted is builtFrom)
            return;

        // Everything that can fail comes first, and the old parts stay then.
        auto parts = wanted is null ? null : wanted.build(this);
        auto top = parts is null ? null : cast(Element) parts.top;

        if (parts !is null && top is null && parts.top !is null)
            throw new Exception("The part at the top of a template has to be an Element.");
        if (top !is null)
            verifyAdoptable(top, Link.visual);

        {
            // What is in the control keeps the keyboard and the mouse meanwhile.
            _changesParts = true;
            scope (exit) _changesParts = false;

            onTemplateRemoved();

            auto former = _parts;
            _parts = null;
            replaceChild(_top, top, Link.visual);
            _parts = parts;

            if (former !is null)
                former.drop();

            onTemplateApplied();
        }

        // Some of it may have no place to be shown any more.
        root.settleInputAsRoot(this);
    }

   /**
    * The part of the template with this name, or null when it has none, or none
    * that is a P.  Null as well before the control has been built: see
    * applyTemplate.
    *
    * A control that needs a part to work asks for it here, in onTemplateApplied,
    * and does without if it is not there.
    */
    final P part(P : Element = Element)(string name)
    {
        return _parts is null ? null : cast(P) _parts.find(name);
    }

    /// The part at the top of the template, or without one what is in the control.
    override @property ChildrenView visualChildren()
    {
        return _parts is null ? logicalChildren : _top.view;
    }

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
    * Called when the parts of the template are about to go, or the control is
    * about to stop drawing itself: whoever has put something into a part takes
    * it out here.
    *
    * An override calls super.
    */
    void onTemplateRemoved()
    {
    }

   /**
    * Called when the control has been built from another template and the parts
    * are in place, or when it has none any more.  Here is where to look for the
    * parts the control works with; see part.
    *
    * An override calls super.
    */
    void onTemplateApplied()
    {
    }

    /// The first part that is a P and that the test lets through, or null.
    final P findPart(P : Element)(scope bool delegate(P) test)
    {
        return _parts is null ? null : _parts.find!P(test);
    }

    /// Whether the control is made of parts, and so does not draw itself.
    final @property bool isTemplated() const pure nothrow @nogc
    {
        return _parts !is null;
    }

    override void prepareToMeasure()
    {
        super.prepareToMeasure();
        applyTemplate();
    }

    override @property bool isBuilt() const
    {
        return !_changesParts && template_ is builtFrom;
    }

    /// A control in a template is one like any other, and has the look they have.
    override @property bool isOpenToStyles() const
    {
        return true;
    }

    /// What the template takes from the control goes on to the parts.
    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        super.propertyChangedInternal(property, metadata, oldValue, newValue);

        if (_parts !is null)
            _parts.ownerChanged(property);
    }

   /**
    * Offers the content what is left after the border and the padding, and
    * asks for that much back plus the two of them.  With a template both are its
    * business, and the part at the top is offered everything.
    *
    * Here and not in ContentControl, although a Control keeps no children
    * itself: whatever a derived one keeps, this is where it goes -- in a single
    * cell inside the border and the padding, which is what a control is until a
    * template gives it a shape.
    */
    override Size measureOverride(Size availableSize)
    {
        if (isTemplated)
            return super.measureOverride(availableSize);

        immutable inset = contentInset;

        immutable inner = Size(atLeastZero(availableSize.width - inset.horizontal),
                               atLeastZero(availableSize.height - inset.vertical));

        Size content;

        foreach (child; visualChildren)
        {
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
        if (isTemplated)
            return super.arrangeOverride(finalSize);

        immutable inset = contentInset;

        immutable inner = Rect(inset.left, inset.top,
                               atLeastZero(finalSize.width - inset.horizontal),
                               atLeastZero(finalSize.height - inset.vertical));

        immutable across = horizontalContentAlignment;
        immutable down = verticalContentAlignment;

        foreach (child; visualChildren)
        {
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
    * keyboard over it.  With a template there is nothing to paint.
    */
    override void onRender(DrawingContext context)
    {
        if (isTemplated)
            return;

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
    * it.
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
    /// Refuses a template for something else before anything has changed.
    static Value fittingTemplate(Object obj, Value value)
    {
        auto wanted = value.empty ? null : value.get!Template;

        if (wanted !is null && !wanted.target.isBaseOf(typeid(obj)))
            throw new Exception("A template for " ~ wanted.target.name
                ~ " cannot be given to " ~ typeid(obj).name ~ ".");

        return Value(wanted);
    }

    /// The template the parts were built from, or null if there are none.
    @property const(Template) builtFrom() const
    {
        return _parts is null ? null : _parts.source;
    }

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

    // What the template has built, and the part at the top of it as a child.
    Parts     _parts;
    OnlyChild _top;
    bool      _changesParts;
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
