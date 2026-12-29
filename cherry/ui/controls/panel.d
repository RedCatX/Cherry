module cherry.ui.controls.panel;

/*
 * This module must not import a control, not even from a unittest.
 *
 * Every panel imports it, and StackPanel and Grid each have a module
 * constructor.  An import from here back to either would put both constructors
 * into one cycle, and D aborts such a binary before main() -- stackpanel.d's
 * banner has the whole story.  Tests that need real panels live with them.
 */

import cherry.ui.element;

/**
 * The base of everything that lays out several children.
 *
 * **A panel is a collection and a way to arrange it, and this class is the
 * first half.** It keeps the children, answers for them to whatever walks the
 * tree, and has them attached and detached; the collection invalidates the
 * layout when it changes.  What is left to a derived class is measureOverride
 * and arrangeOverride.
 *
 * Abstract, because a panel that has not said how it arranges its children is
 * not one yet.
 *
 * Only for containers of many.  Something that holds a single child -- a
 * border, a scroll viewer, a control with content -- is not a Panel: it would
 * inherit a collection it has to refuse every second element of.
 *
 * **Walk logicalChildren in a layout pass, not children.** Arranging a child
 * can run a handler that adds or removes another one, and only the first of
 * the two is a snapshot.
 */
abstract class Panel : Element
{
    this()
    {
        _children = new Elements(this);
    }

   /**
    * The children, in the order they are laid out and drawn.
    *
    * `panel.children.add(button)`, and everything else Elements can do.
    *
    * Final, so that no panel ends up with a second collection beside this one,
    * one of them laid out and the other filled.
    *
    * There is no setter: the collection belongs to the panel for good, and
    * what changes is what is in it.
    */
    final @property inout(Elements) children() inout pure nothrow @safe @nogc
    {
        return _children;
    }

    /// The children as the tree sees them; see Element.logicalChildren.
    final override @property ChildrenView logicalChildren()
    {
        return _children.snapshot;
    }

    /// ditto
    final override @property size_t childCount() const pure nothrow @nogc
    {
        return _children.length;
    }

   /**
    * Element's own way of changing children, carried over to the collection.
    *
    * Final because overriding one of these would not do what it looks like: a
    * change made through `children` does not pass through here.  A panel that
    * wants to know about every change subscribes to `children.onChanged`.
    *
    * Throws: Exception in the cases Element's own versions do; the classes
    * thrown are those of Elements.
    */
    final override void addChild(Element child)
    {
        _children.add(child);
    }

    /// ditto
    final override void insertChild(size_t index, Element child)
    {
        // Elements only asserts this, and an assert is gone from a release
        // build.
        if (index > _children.length)
            throw new Exception("Child index is out of range.");

        _children.insert(child, index);
    }

    /// ditto
    final override void removeChild(Element child)
    {
        _children.remove(child);
    }

    /// ditto
    final override void clearChildren()
    {
        _children.clear();
    }

private:
    Elements _children;
}

version (unittest)
{
    import cherry.platform.render : Rect, Size;

   /// The least a panel can be: it says nothing and arranges like an Element.
    private static class Bare : Panel
    {
    }

   /// Writes down what it is told about joining and leaving a tree.
    private static class Told : Element
    {
        Element joined;
        Element left;
        int     calls;

        protected override void onAttached(Element parent)
        {
            assert(this.parent is parent, "told after the fact, not before it");
            joined = parent;
            ++calls;
        }

        protected override void onDetached(Element oldParent)
        {
            assert(parent is null);
            left = oldParent;
            ++calls;
        }
    }
}

unittest
{
    // One storage behind every way in: what goes through the collection is
    // what the rest of the framework sees, and the other way round.
    import std.algorithm.comparison : equal;

    static assert(__traits(isAbstractClass, Panel));

    auto panel = new Bare;
    auto a = new Element;
    auto b = new Element;
    auto c = new Element;

    panel.children.add(a);
    panel.addChild(c);
    panel.insertChild(1, b);

    assert(panel.children[].equal!"a is b"([a, b, c]));
    assert(panel.childCount == 3 && panel.childAt(1) is b);
    assert(panel.logicalChildren.equal!"a is b"([a, b, c]));
    assert(panel.descendants.equal!"a is b"([a, b, c]));
    assert(panel.visualChildCount == 3 && panel.visualChild(2) is c);

    // Through a reference that knows nothing about panels.
    Element element = panel;
    assert(element.children.equal!"a is b"([a, b, c]));

    assert(b.parent is panel && b.logicalParent is panel && b.visualParent is panel);

    b.detach();
    assert(panel.children[].equal!"a is b"([a, c]));

    panel.removeChild(a);
    assert(panel.children.length == 1 && a.parent is null);

    panel.clearChildren();
    assert(panel.children.empty && c.parent is null);
}

unittest
{
    // What Element refuses a panel refuses too, whichever way it is asked.
    import std.exception : assertThrown;

    auto outer = new Bare;
    auto inner = new Bare;
    auto child = new Element;

    outer.children.add(inner);
    inner.children.add(child);

    assertThrown!Exception(outer.addChild(null));
    assertThrown!Exception(outer.addChild(inner));
    assertThrown!Exception(outer.addChild(child));
    assertThrown!Exception(inner.addChild(outer));
    assertThrown!Exception(outer.removeChild(child));
    assertThrown!Exception(outer.removeChild(null));
    assertThrown!Exception(outer.insertChild(5, new Element));

    // An ordinary element on the way does not hide the cycle.
    auto plain = new Element;
    inner.children.add(plain);
    auto lowest = new Bare;
    plain.addChild(lowest);
    assertThrown!ElementParentException(lowest.children.add(outer));

    assert(outer.children.length == 1 && inner.children.length == 2);
}

unittest
{
    // An element hears about every way in and out of a panel, once each.
    auto panel = new Bare;
    auto a = new Told;
    auto b = new Told;

    panel.children.add(a);
    assert(a.joined is panel && a.calls == 1);

    panel.children[0] = b;
    assert(a.left is panel && a.calls == 2, "replaced is removed");
    assert(b.joined is panel && b.calls == 1);

    panel.children.remove(b);
    assert(b.left is panel && b.calls == 2);

    // Assigning an array empties the collection first, so an element that is
    // in both contents leaves and comes back.
    panel.children.add(a);
    auto children = panel.children;
    children = [cast(Element) b, a];
    assert(a.calls == 5 && b.calls == 3);

    panel.children.clear();
    assert(a.calls == 6 && b.calls == 4);
    assert(a.parent is null && b.parent is null);
}

unittest
{
    // An element told that it joined may leave again at once: by then the
    // notification is over and the collection takes changes.
    static class Shy : Element
    {
        protected override void onAttached(Element parent) { detach(); }
    }

    auto panel = new Bare;
    auto shy = new Shy;

    panel.children.add(shy);
    assert(panel.children.empty && shy.parent is null);
}

unittest
{
    // A handler that throws does not undo the change, so the element still has
    // to hear about it.
    import cherry.core.containers.collection : ChangedEventArgs, OperationKind;
    import std.exception : assertThrown;

    auto panel = new Bare;
    auto a = new Told;

    void refuse(OperationKind kind, ChangedEventArgs args)
    {
        throw new Exception("no");
    }

    panel.children.onChanged ~= &refuse;

    assertThrown(panel.children.add(a));
    assert(panel.children.length == 1 && a.parent is panel);
    assert(a.joined is panel);

    // Throwing before a removal is the one that does stop it.
    assertThrown(panel.children.remove(a));
    assert(panel.children.length == 1 && a.calls == 1);
}

unittest
{
    // Every change of the collection is a change of the layout, with nobody
    // asking for it.
    auto panel = new Bare;
    auto a = new Element;
    auto b = new Element;
    a.width = 40;
    a.height = 10;
    b.width = 70;
    b.height = 20;

    void settle()
    {
        panel.measure(Size(500, 400));
        panel.arrange(Rect(0, 0, 500, 400));
        assert(panel.isMeasureValid && panel.isArrangeValid);
    }

    settle();
    panel.children.add(a);
    assert(!panel.isMeasureValid);
    settle();
    assert(panel.desiredSize == Size(40, 10));
    assert(a.actualWidth == 40, "measured and placed by what Element does on its own");

    panel.children.add(b);
    assert(!panel.isMeasureValid);
    settle();
    assert(panel.desiredSize == Size(70, 20));

    panel.children.move(0, 1);
    assert(!panel.isMeasureValid);
    settle();

    panel.children[0] = new Element;
    assert(!panel.isMeasureValid);
    assert(!b.isMeasureValid, "and what left has to be measured again wherever it goes");
    settle();
    assert(panel.desiredSize == Size(40, 10));

    panel.children.clear();
    assert(!panel.isMeasureValid);
    settle();
    assert(panel.desiredSize == Size(0, 0));
}
