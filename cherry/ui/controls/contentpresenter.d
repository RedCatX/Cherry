module cherry.ui.controls.contentpresenter;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.  content.d imports this module,
 * and window.d that one, so none of the three may be imported from here.
 */

import cherry.core.juice.convert : juiceContent;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.textblock;
import cherry.ui.element;

/**
 * The place in a template where the content of the control goes.
 *
 * ---
 * auto look = new TemplateFor!Button;
 * auto presenter = look.add!Border.add!ContentPresenter;
 * presenter.margin = b => b.padding;
 * ---
 *
 * In the template of a ContentControl it shows the content of that control, and
 * nothing need be said about it.  Elsewhere, or to show something else, it is
 * given a content of its own.
 *
 * An element is shown as it is.  It goes on belonging to the control it was put
 * into; one that belongs to nobody belongs to the presenter.  For anything else
 * a TextBlock is made that says what it is: `button.content = "Close"` is all it
 * takes to have words on a button.
 *
 * It has the colour and the font of the control, like everything that is inside
 * of it, and they can be set here for the content alone:
 * `look.when(b => b.isPressed)[presenter].foreground = grey`.
 */
@juiceContent("content")
class ContentPresenter : Element
{
    shared static this()
    {
        contentProperty = Property.register("content", getRtti!Value(),
            getRtti!ContentPresenter(), contentMetadata(&fittingContent, &contentChanged));
    }

    static immutable(Property) contentProperty;

    mixin TextProperties;

    /// What is shown here: an element, or anything that can be put into words.
    final @property Value content() const
    {
        return getValue(contentProperty);
    }

    /// ditto
    final @property void content(T)(T value)
    {
        setValue(contentProperty, contentOf(value));
    }

    /// The content, if it is an element that belongs to nobody else.
    override @property ChildrenView logicalChildren()
    {
        return _shown.has(Link.logical) ? _shown.view : ChildrenView.init;
    }

    /// ditto
    override @property size_t childCount() const pure nothrow @nogc
    {
        return _shown.has(Link.logical) ? 1 : 0;
    }

    /// The content, or the text that stands for it.
    override @property ChildrenView visualChildren()
    {
        return _shown.view;
    }

protected:
    override void detachChild(Element child)
    {
        content = null;
    }

private:
    static Value fittingContent(Object obj, Value value)
    {
        value = checkedContent(value);

        auto presenter = cast(ContentPresenter) obj;
        auto element = elementIn(value);

        if (element !is null && element !is presenter._shown.element)
            presenter.verifyAdoptable(element, linkTo(element));

        return value;
    }

    static void contentChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto presenter = cast(ContentPresenter) cast() obj)
            presenter.settleContent();
    }

    /// Goes by what there is now, and not by what has just changed: whoever hears
    /// of a child that comes or goes may have changed it again.
    void settleContent()
    {
        auto value = content;
        auto element = elementIn(value);

        if (element is null)
            replaceChild(_shown, labelFor(value, _shown.element, this), Link.visual);
        else if (element !is _shown.element)
            replaceChild(_shown, element, linkTo(element));
    }

    static Link linkTo(Element element)
    {
        return element.parent is null ? Link.both : Link.visual;
    }

    OnlyChild _shown;
}

package:

/// How a class registers a content of its own: anything at all, and nothing to
/// begin with.
PropertyMetadata contentMetadata(CoerceValueCallback coerce,
                                 void function(const(Object), const(Value), const(Value)) changed)
{
    PropertyMetadata metadata;
    metadata.defaultValue = Value.init;
    metadata.onCoerceValue = coerce;
    metadata.onPropertyChanged ~= changed;
    return metadata;
}

/// What the program assigns to a content, as a Value.
Value contentOf(T)(T value)
{
    static if (is(T == typeof(null)))
        return Value.init;
    else static if (is(T == Value))
        return value;
    else
    {
        static assert(!is(T : const(Element)[]),
            "a content is one element; to show several, put them into a panel");

        return Value(value);
    }
}

/// Refuses what is no content, and makes nothing at all out of a null.
Value checkedContent(Value value)
{
    immutable type = value.typeinfo.type;

    if (type == Rtti.Type.Null || (type == Rtti.Type.Class && value.get!Object is null))
        return Value.init;

    if (auto array = cast(immutable(RttiArrayType)) value.typeinfo)
        if (getRtti!Element().isAssignableFrom(array.elementType))
            throw new Exception("A content is one element.  To show several, put them into a panel.");

    return value;
}

/// The element a content is, or null if it is something else.
Element elementIn(Value content)
{
    return content.typeinfo.type == Rtti.Type.Class ? cast(Element) content.get!Object : null;
}

/*
 * The text that stands for a content that is no element, or null if there is no
 * content.
 *
 * Params:
 *   present = what is shown so far; if that is such a text it is used again
 *   owner = who shows it
 */
TextBlock labelFor(Value content, Element present, Element owner)
{
    if (content.empty)
        return null;

    auto label = present !is null && present.templateOwner is owner ? cast(TextBlock) present : null;

    if (label is null)
    {
        label = new TextBlock;
        label.madeFor(owner);
    }

    label.text = content.toString();
    return label;
}

version (unittest)
{
    import cherry.platform.render : Rect, Size;

    import std.exception : assertThrown;
}

unittest
{
    // An element as it is, and a text for anything else.  The same text says the
    // next thing.
    auto presenter = new ContentPresenter;
    assert(presenter.content.empty && presenter.visualChildCount == 0);

    presenter.content = "Close";
    auto label = cast(TextBlock) presenter.visualChild(0);
    assert(label.text == "Close" && presenter.content.get!string == "Close");
    assert(label.templateOwner is presenter && label.parent is null && presenter.childCount == 0);

    presenter.content = 42;
    assert(presenter.visualChild(0) is label && label.text == "42");

    auto element = new TextBlock;
    element.text = "its own";
    presenter.content = element;
    assert(presenter.visualChildCount == 1 && presenter.visualChild(0) is element);
    assert(element.parent is presenter && presenter.childAt(0) is element && element.templateOwner is null);
    assert(label.visualParent is null);

    presenter.content = "Close";
    assert(presenter.visualChild(0) !is element && element.text == "its own");
    assert(element.parent is null && element.visualParent is null);

    presenter.content = element;
    element.detach();
    assert(presenter.content.empty && presenter.visualChildCount == 0);

    // Nothing is nothing, whatever its type.
    presenter.content = "Close";
    presenter.content = cast(Element) null;
    assert(presenter.content.empty && presenter.visualChildCount == 0);
}

unittest
{
    // It takes only what it can show, and what it had stays when it refuses.
    auto presenter = new ContentPresenter;
    auto elsewhere = new TestContainer;
    auto taken = new Element;
    elsewhere.children.add(taken);
    presenter.content = "Close";

    assertThrown!ElementParentException(presenter.content = taken);
    assertThrown!ElementParentException(presenter.content = presenter);
    assertThrown(presenter.setValue(ContentPresenter.contentProperty, Value([new Element, new Element])));
    assert(presenter.content.get!string == "Close" && taken.parent is elsewhere);

    static assert(!__traits(compiles, presenter.content = [new Element, new Element]));
}

unittest
{
    // As big as what it shows, and what it shows has all of it.
    auto presenter = new ContentPresenter;
    auto box = new Element;
    box.minWidth = 40;
    box.minHeight = 20;
    presenter.content = box;

    presenter.measure(Size(100, 100));
    assert(presenter.desiredSize == Size(40, 20));
    presenter.arrange(Rect(0, 0, 100, 50));
    assert(box.arrangedRect == Rect(0, 0, 100, 50));

    // The font and the colour are for the text in it.
    presenter.content = "Close";
    presenter.fontSize = 30;
    assert((cast(TextBlock) presenter.visualChild(0)).fontSize == 30);
}
