module cherry.ui.styledelement;

/*
 * This module must import nothing of cherry.ui but style.d, which imports none
 * of it.
 *
 * Everything in cherry.ui sits on top of this module, and element.d -- which
 * has a module constructor -- is in an import cycle with layout.d.  There is a
 * constructor here as well, for the `style` property.  If an import led from
 * here into that cycle, every binary built against the framework would abort
 * before main(), with a cyclic-dependency error that names neither the import
 * nor the property behind it.  visual.d keeps out of it the same way.
 */

import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.style;

/**
 * The layer that carries what an object is *told* to look like: styles,
 * resources, the data context, bindings -- and the link those walk.
 *
 * Two of them are here: property value inheritance and the lookup of styles
 * both go by `above`.  Resource lookup upwards and DataContext downwards will as
 * well when they arrive.
 *
 * **Which style an element has**: its own `style` if it was given one, and
 * otherwise the one that the nearest element above it has among its `styles`
 * for the class of this one or a class it is derived from.  One style at a
 * time: they are not laid over one another, and whoever wants to add to a
 * style bases another one on it.
 *
 * What a template builds is closed to that.  A style for texts on a window is
 * for the texts the program has put there, and not for the one a button draws
 * its caption with; that one follows the button.  A part that is a control is
 * the exception: a style for scroll bars means those in a list as well.
 *
 * **Why this sits below Visual** (Avalonia's placement, not WPF's): neither
 * walk needs the walker to be visual.  A resource dictionary on a style, a
 * binding source on a non-visual object, an item in a collection that has not
 * been realised into anything on the screen -- all of them take part in this
 * layer and none of them draw.  Putting it under Visual is what will let them.
 *
 * The links themselves are not kept here.  Element has them for everything on
 * the screen, and the tracks of a Grid answer with their grid.
 */
class StyledElement : CherryObject
{
    shared static this()
    {
        PropertyMetadata styleMeta;
        styleMeta.defaultValue = Value(cast(Style) null);
        styleMeta.onCoerceValue = &fittingStyle;
        styleMeta.onPropertyChanged ~= &styleChanged;

        styleProperty = Property.register("style",
            getRtti!Style(), getRtti!StyledElement(), styleMeta);
    }

    static immutable(Property) styleProperty;

   /**
    * The style of this element, or null to have the one that is meant for its
    * class where it is.
    *
    * It has to be for the class of this element or for one above it.
    */
    @property Style style() const
    {
        return getValue(styleProperty).get!Style;
    }

    /// ditto
    @property void style(Style value)
    {
        setValue(styleProperty, Value(value));
    }

   /**
    * The styles for everything inside of this element, by class.  The element
    * itself does not take part: a style for windows among the styles of a window
    * is for the windows in it, of which there are none.
    */
    final @property Styles styles()
    {
        if (_styles is null)
            _styles = new Styles(&restyleBelow);

        return _styles;
    }

   /**
    * The node above this one in the logical tree, or null at its top.
    *
    * Public and virtual because it is the tree's navigation API, in the way
    * WPF spells it `LogicalTreeHelper.GetParent`.  It cannot be `package`
    * even though only the framework answers it today: D makes a `package`
    * method non-virtual, so an override would be silently ignored and the
    * chain would stop at every level.
    */
    @property inout(StyledElement) logicalParent() inout
    {
        return null;
    }

   /**
    * The node that inherited values and styles come from, or null at the top:
    * the logical parent, unless a layer that also shows things on the screen
    * knows of a nearer one.  See Element.above.
    */
    @property inout(StyledElement) above() inout
    {
        return logicalParent;
    }

   /**
    * The element this one was made for, as a part of its template or to show
    * its content.  Null for what the program has made and put somewhere itself.
    */
    final @property inout(StyledElement) templateOwner() inout pure nothrow @nogc
    {
        return _templateOwner;
    }

package(cherry.ui):
   /*
    * Notes down whom the element has been made for, before it gets its place.
    * The template that made it wants to hear of its properties, too, and knows
    * it by a number.
    */
    final void madeFor(StyledElement owner, Styling maker = null, size_t part = 0)
    {
        _templateOwner = owner;
        _maker = maker;
        _part = cast(uint) part;
    }

protected:
   /**
    * Inherited property values come from above.
    *
    * This is the whole of what connects the property store to a tree, and it
    * is expressed once, here, rather than in each layer that happens to have
    * one.  CherryObject asks; `above` answers.
    *
    * `above` is `inout` precisely so this can be written without a cast: the
    * readers in CherryObject are const, and a walk that had to cast its own
    * constness away to take one step would be a walk nobody could trust.
    *
    * The way down belongs to whoever keeps the children, because only it knows
    * them: Element answers eachInheritanceChild with its own, and Grid adds the
    * definitions of its rows and columns.
    */
    override @property const(CherryObject) inheritanceParent() const
    {
        return above;
    }

   /**
    * Whether the styles from above are for this one as well, although it was
    * made by a template.
    */
    @property bool isOpenToStyles() const
    {
        return false;
    }

   /**
    * To be called when there is another element above this one, once the tree is
    * whole again.  It and everything below it hear which inherited values have
    * changed with the new place, and get the styles that are meant for them
    * there.
    *
    * Params:
    *     former = the one that was above before, or null if there was none
    */
    final void placeChanged(StyledElement former)
    {
        inheritanceParentChanged(former);

        // Most trees are put together before they come into a window, and in
        // most places there is no style to be found on the way up.
        if (hasStylesFrom(former) || hasStylesFrom(above))
            restyle();
    }

    /// The states of a style depend on properties, and so may its values.
    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        super.propertyChangedInternal(property, metadata, oldValue, newValue);

        if (_styling !is null)
            _styling.propertyChanged(property);
        if (_maker !is null)
            _maker.propertyChanged(property, _part);
    }

private:
    /// Refuses a style for something else before anything has changed.
    static Value fittingStyle(Object obj, Value value)
    {
        if (value.empty)
            return Value(cast(Style) null);

        auto style = value.get!Style;

        if (style !is null && !style.target.isBaseOf(typeid(obj)))
            throw new Exception("A style for " ~ style.target.name
                ~ " cannot be given to " ~ typeid(obj).name ~ ".");

        return value;
    }

    static void styleChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto element = cast(StyledElement) cast() obj)
            element.settleStyle();
    }

   /*
    * Puts the style to work that the element should have now, if that is not
    * the one it has.  It goes by what is there and not by what has just changed,
    * so calling it once too often does nothing.
    */
    void settleStyle()
    {
        auto wanted = style;
        if (wanted is null)
            wanted = styleFromAbove();

        if (_styling is null)
        {
            if (wanted is null)
                return;

            _styling = new Styling(this, ValueOrigin.style);
        }

        if (_styling.style !is wanted)
            _styling.change(wanted);
    }

    /// The same for this element and everything below it.
    void restyle()
    {
        settleStyle();
        restyleBelow();
    }

    /// ditto
    void restyleBelow()
    {
        eachInheritanceChild((CherryObject child) {
            if (auto element = cast(StyledElement) child)
                element.restyle();
        });
    }

    Style styleFromAbove()
    {
        // Out of a template only what is open to it can see.
        auto end = isOpenToStyles ? null : templateOwner;

        for (auto place = above; place !is null && place !is end; place = place.above)
            if (place._styles !is null)
                if (auto found = place._styles.find(typeid(this)))
                    return found;

        return null;
    }

    static bool hasStylesFrom(StyledElement element)
    {
        for (; element !is null; element = element.above)
            if (element._styles !is null && !element._styles.empty)
                return true;

        return false;
    }

    // Whom it was made for, and the template at work there; see madeFor.
    StyledElement _templateOwner;
    Styling       _maker;
    uint          _part;

    // For those below, and null until somebody asks for it.
    Styles  _styles;

    // The style at work here, and null until there has been one.
    Styling _styling;
}

unittest
{
    // The seam on its own, with no element tree under it.
    //
    // Element has the tree today and its own test walks inheritance through it,
    // which is the case that matters in practice.  This one is the case that
    // matters to the design: a StyledElement that is not an Element, chained by
    // nothing but logicalParent, inherits all the same.  It is what says the
    // walk belongs to this layer rather than to the element tree that currently
    // supplies it -- and it is written here without importing element.d, which
    // would put this module in the import cycle the banner above is about.
    static class Node : StyledElement
    {
        Node above;

        override @property inout(StyledElement) logicalParent() inout
        {
            return above;
        }
    }

    PropertyMetadata meta;
    meta.defaultValue = Value(10);
    meta.inherits = true;
    auto sizeProperty = Property.register("styledInheritedSize",
        getRtti!int(), getRtti!Node(), meta);

    auto root  = new Node;
    auto inner = new Node;
    auto leaf  = new Node;
    inner.above = root;
    leaf.above = inner;

    assert(leaf.getValue(sizeProperty).get!int == 10, "nobody has said otherwise");

    root.setValue(sizeProperty, Value(20));
    assert(leaf.getValue(sizeProperty).get!int == 20, "across two levels");
    assert(!leaf.hasLocalValue(sizeProperty));

    inner.setValue(sizeProperty, Value(30));
    assert(leaf.getValue(sizeProperty).get!int == 30, "and the nearest one wins");

    // Breaking the chain is breaking the inheritance: with nothing else above
    // them, the walk is the logical parent.
    inner.above = null;
    assert(leaf.getValue(sizeProperty).get!int == 30);
    inner.clearValue(sizeProperty);
    assert(leaf.getValue(sizeProperty).get!int == 10, "cut off from root");
}

version (unittest)
{
    /// Enough of a tree to look for styles in.
    private class Branch : StyledElement
    {
        shared static this()
        {
            PropertyMetadata meta;
            meta.defaultValue = Value(0);
            colorProperty = Property.register("color", getRtti!int(), getRtti!Branch(), meta);

            PropertyMetadata inheritedMeta;
            inheritedMeta.defaultValue = Value(0);
            inheritedMeta.inherits = true;
            inkProperty = Property.register("ink", getRtti!int(), getRtti!Branch(), inheritedMeta);
        }

        static immutable(Property) colorProperty;
        static immutable(Property) inkProperty;

        @property int color() const { return getValue(colorProperty).get!int; }
        @property void color(int value) { setValue(colorProperty, Value(value)); }
        @property int ink() const { return getValue(inkProperty).get!int; }
        @property void ink(int value) { setValue(inkProperty, Value(value)); }

        void add(Branch child)
        {
            child._above = this;
            _below ~= child;
            child.placeChanged(null);
        }

        void drop()
        {
            import std.algorithm.searching : countUntil;

            auto former = _above;
            immutable i = former._below.countUntil!(b => b is this);

            former._below = former._below[0 .. i] ~ former._below[i + 1 .. $];
            _above = null;
            placeChanged(former);
        }

        override @property inout(StyledElement) logicalParent() inout { return _above; }

        protected override @property bool isOpenToStyles() const { return open; }

        bool open;

        protected override void eachInheritanceChild(scope void delegate(CherryObject child) visit)
        {
            foreach (child; _below)
                visit(child);
        }

        Branch   _above;
        Branch[] _below;
    }

    private class Twig : Branch
    {
    }

    private final class Leaf : Twig
    {
    }

    /// A style that says nothing but a colour.
    private Style colored(T)(int color)
    {
        auto style = new StyleFor!T;
        style.color = color;
        return style;
    }
}

unittest
{
    // Its own style first, and then the nearest one from above: for its class,
    // or for the closest class it is derived from.
    auto root = new Branch;
    auto inner = new Branch;
    auto leaf = new Leaf;
    root.add(inner);
    inner.add(leaf);
    assert(leaf.color == 0);

    root.styles.add(colored!Branch(1));
    assert(leaf.color == 1 && inner.color == 1);
    assert(root.color == 0, "they are for what is inside");

    root.styles.add(colored!Twig(2));
    assert(leaf.color == 2 && inner.color == 1);

    inner.styles.add(colored!Branch(3));
    assert(leaf.color == 3, "nearer, although for a class further off");

    leaf.style = colored!Leaf(4);
    assert(leaf.color == 4);
    leaf.color = 5;
    leaf.style = colored!Twig(6);
    assert(leaf.color == 5 && leaf.valueOrigin(Branch.colorProperty) == ValueOrigin.local);
    leaf.clearValue(Branch.colorProperty);
    assert(leaf.color == 6);

    // And back the same way.
    leaf.style = null;
    assert(leaf.color == 3);
    inner.styles.clear();
    assert(leaf.color == 2);
    root.styles.remove(1);
    assert(leaf.color == 1);

    // Another one for the same class counts instead of the first.
    root.styles.add(colored!Branch(7));
    assert(leaf.color == 7);
    root.styles[1] = colored!Branch(8);
    assert(leaf.color == 8);
}

unittest
{
    // The styles are those of the place: a branch gets them as it comes, with
    // everything on it, and leaves them behind as it goes.
    auto root = new Branch;
    root.styles.add(colored!Leaf(1));

    auto branch = new Branch;
    auto leaf = new Leaf;
    branch.add(leaf);
    assert(leaf.color == 0);

    root.add(branch);
    assert(leaf.color == 1);

    branch.drop();
    assert(leaf.color == 0);

    auto other = new Branch;
    other.styles.add(colored!Leaf(2));
    other.add(branch);
    assert(leaf.color == 2);
}

unittest
{
    // What was made for another one gets no styles from outside of that one,
    // unless it is open to them.
    auto root = new Branch;
    auto maker = new Branch;
    auto inside = new Branch;
    auto part = new Leaf;
    auto open = new Leaf;

    part.madeFor(maker);
    open.madeFor(maker);
    open.open = true;

    root.add(maker);
    maker.add(inside);
    inside.add(part);
    inside.add(open);

    root.styles.add(colored!Leaf(1));
    maker.styles.add(colored!Leaf(2));
    assert(part.color == 0 && open.color == 2);

    inside.styles.add(colored!Leaf(3));
    assert(part.color == 3 && open.color == 3);
}

unittest
{
    // What a style gives an element that others inherit reaches them, and what
    // they inherit can switch a state of theirs.
    auto root = new Branch;
    auto leaf = new Leaf;
    root.add(leaf);

    auto dark = new StyleFor!Branch;
    dark.ink = 9;
    root.style = dark;
    assert(leaf.ink == 9 && leaf.valueOrigin(Branch.inkProperty) == ValueOrigin.inherited);

    auto readable = new StyleFor!Leaf;
    readable.when(b => b.ink > 5).color = 1;
    leaf.style = readable;
    assert(leaf.color == 1);

    root.style = null;
    assert(leaf.ink == 0 && leaf.color == 0);
}

unittest
{
    // A style for something else is refused, and the one before it stays.
    import std.exception : assertThrown;

    auto twig = new Twig;
    twig.style = colored!Twig(1);

    assertThrown(twig.style = colored!Leaf(2));
    assert(twig.color == 1);
    assertThrown(twig.styles.add(cast(Style) null));

    // A style has no business with who has which style.
    assertThrown((new StyleFor!Twig).set(StyledElement.styleProperty, Value(colored!Twig(3))));

    twig.clearValue(StyledElement.styleProperty);
    assert(twig.color == 0);
}
