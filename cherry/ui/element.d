module cherry.ui.element;

import cherry.core.multicast : event;
import cherry.core.obj;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.core.containers.collection;
import cherry.platform.render : DrawingContext, Matrix, Rect, Size, Thickness;
import cherry.ui.event;
import cherry.ui.layout : LayoutManager;
import cherry.ui.palette : Palette;
import cherry.ui.style : Styling;
import cherry.ui.theme : Theme;
import cherry.ui.styledelement;
import cherry.ui.visual;

/**
 * Where an element sits in the horizontal room its parent gave it.
 *
 * Stretch is the odd one out: the other three place the element at the size it
 * asked for and leave the rest of the room empty, while stretch makes it take
 * the room instead.  An element that cannot stretch -- one with a width of its
 * own, or a maximum, or content needing more room than there is -- falls back
 * to the middle, or to the left edge when it overflows, so that what gets cut
 * off is the far side rather than both.
 *
 * The member order is WPF's, which means the enum's own `.init` is `left`
 * while the property defaults to `stretch`.  They differ on purpose: an
 * alignment nobody chose should fill the space, but a bare `HorizontalAlignment`
 * variable has to start somewhere and the familiar numbering is worth more
 * than the coincidence.
 */
enum HorizontalAlignment
{
    left,
    center,
    right,
    stretch
}

/// ditto, vertically.
enum VerticalAlignment
{
    top,
    center,
    bottom,
    stretch
}

/// The two ways in which one element can be the child of another.
enum Link
{
    /// It has been put in there, by the program or in markup: see Element.parent.
    logical = 1,

    /// It is shown there: see Element.visualParent.
    visual = 2,

    both = logical | visual
}

/**
 * What the elements have in common that are one stop for the Tab key: something they are
 * all in, a name, or both.  Without either it is none; see Element.tabGroup.
 */
struct TabGroup
{
    Element owner;
    string  name;

    /// Whether it is one at all.
    bool opCast(T : bool)() const pure nothrow @nogc
    {
        return owner !is null || name.length > 0;
    }
}

/**
 * Base class for every node of the element tree.
 *
 * The tree models containment -- the analogue of Delphi's TControl.Parent, not
 * TComponent.Owner.  Non-visual property-bearing objects (fonts, brushes,
 * styles) remain plain CherryObjects and never enter it.
 *
 * **An element has its place in two trees.** Its `parent` is what the program
 * has put it into, and its `visualParent` is what shows it: lays it out, draws
 * it and finds it under the mouse.  Nearly everywhere the two are the same.
 * They are not where a template builds a control: the picture on a button
 * belongs to the button and is shown by a part somewhere inside of it, and
 * those parts are shown by the button and belong to nobody.
 *
 * What travels through the tree without being about places on the screen goes by
 * a third link, made of the two: the element `above` is the one that shows this
 * one or, as long as nobody does, the one it belongs to.  Events go up along it;
 * inherited values, styles and being disabled come down.  So a colour that a
 * template sets on the way reaches the picture on the button, and a button gets
 * its font from the window before it has ever been laid out.
 *
 * **It keeps no children itself.** Where they are is the business of the
 * containers: a Panel has a collection of them, a ContentControl has one.  What
 * is here is the three members a container answers with -- childCount,
 * logicalChildren and detachChild -- and the four it calls: adoptChild and
 * releaseChild when a child comes and goes, and announceAttached and
 * announceDetached to tell the child, once the container is done.  A container
 * of one has all four in replaceChild.  Everything that walks the tree goes
 * through the first three and never has to know which container it is in.
 *
 * A container that shows something else than what is in it answers with a
 * fourth, visualChildren, and says with a Link which way a child comes or goes.
 *
 * Invariants, kept by adoptChild and releaseChild:
 *   - a child's parent is always the element that keeps it;
 *   - an element can have at most one parent (detach before re-adding), and at
 *     most one other element that shows it;
 *   - the tree is acyclic (an ancestor cannot become a child).
 */
class Element : Visual
{
    shared static this()
    {
        PropertyMetadata paletteMeta;
        paletteMeta.defaultValue = Value(cast(Palette) null);
        paletteMeta.inherits = true;
        paletteMeta.onCoerceValue = &usedPalette;
        paletteMeta.onCompleteValue = &completePalette;

        paletteProperty = Property.register("palette", getRtti!Palette(), getRtti!Element(), paletteMeta);

        // After the palette: an element that comes into a window hears of its
        // inherited values in this order, and has the colours by the time it gets
        // a style that names them.
        PropertyMetadata themeMeta;
        themeMeta.defaultValue = Value(cast(Theme) null);
        themeMeta.inherits = true;
        themeMeta.onCoerceValue = &usedTheme;

        themeProperty = Property.register("theme", getRtti!Theme(), getRtti!Element(), themeMeta);

        // Unset by default.  A size an element was never given is not zero and
        // not any other number: it is a question the layout answers, and only
        // an element that was told otherwise overrides the answer.
        PropertyMetadata sizeMeta;
        sizeMeta.defaultValue = Value.init;
        sizeMeta.affectsMeasure = true;

        widthProperty  = Property.register("width",  getRtti!float(), getRtti!Element(), sizeMeta);
        heightProperty = Property.register("height", getRtti!float(), getRtti!Element(), sizeMeta);

        // The arranged size, written by arrange() and by nothing else: the key
        // stays private, so the only way into these is through the layout pass
        // that produced them.
        PropertyMetadata actualMeta;
        actualMeta.defaultValue = Value(0.0f);

        actualWidthKey  = Property.registerReadOnly("actualWidth",  getRtti!float(), getRtti!Element(), actualMeta);
        actualHeightKey = Property.registerReadOnly("actualHeight", getRtti!float(), getRtti!Element(), actualMeta);

        // Written by the input code as the pointer moves and by nothing else,
        // so it takes a key too.
        //
        // No affectsRender, deliberately.  Most elements on the chain look
        // exactly the same hovered as not -- every container between the
        // pointer and the window is on it -- and a flag here would ask each of
        // them for a repaint on every crossing.  What does change is redrawn on
        // account of that change: a style that has another background for it
        // sets the background, and a control that draws itself another way says
        // so from its handler.
        PropertyMetadata mouseOverMeta;
        mouseOverMeta.defaultValue = Value(false);

        isMouseOverKey = Property.registerReadOnly("isMouseOver", getRtti!bool(), getRtti!Element(), mouseOverMeta);

        // False, so that the elements the keyboard walks are the ones that were
        // built to be walked.  Every container between a control and the window
        // is an Element, and a Tab that stopped on each of them would be a Tab
        // nobody could use; Control turns it on for itself.  WPF's
        // UIElement.Focusable defaults to false for the same reason.
        PropertyMetadata focusableMeta;
        focusableMeta.defaultValue = Value(false);

        focusableProperty = Property.register("focusable", getRtti!bool(), getRtti!Element(), focusableMeta);

        // True, because a focusable element that Tab skips is the exception --
        // something reachable by clicking or by code but deliberately out of
        // the walk, like a scroll viewer or the drawing area of an editor.
        PropertyMetadata tabStopMeta;
        tabStopMeta.defaultValue = Value(true);

        isTabStopProperty = Property.register("isTabStop", getRtti!bool(), getRtti!Element(), tabStopMeta);

        // No affectsRender, exactly as IsMouseOver carries none: the element
        // that looks different says so itself.  Every ancestor of the
        // focused element is not marked at all -- that is IsFocusWithin, which
        // needs the chain diff hover already has and is its own piece of work.
        PropertyMetadata focusedMeta;
        focusedMeta.defaultValue = Value(false);

        isFocusedKey = Property.registerReadOnly("isFocused", getRtti!bool(), getRtti!Element(), focusedMeta);

        // This one is there to be drawn, and it is one element at a time, so it
        // does ask for the repaint.
        PropertyMetadata focusVisibleMeta;
        focusVisibleMeta.defaultValue = Value(false);
        focusVisibleMeta.affectsRender = true;

        isFocusVisibleKey = Property.registerReadOnly("isFocusVisible",
            getRtti!bool(), getRtti!Element(), focusVisibleMeta);

        // Written by the window, which is the only one that sees both the
        // keyboard and the whole tree.
        PropertyMetadata defaultedMeta;
        defaultedMeta.defaultValue = Value(false);

        isDefaultedKey = Property.registerReadOnly("isDefaulted",
            getRtti!bool(), getRtti!Element(), defaultedMeta);

        // Two properties for what WPF does with one, because there are two
        // questions: what this element was told, and what came of it once
        // everything above has had its say.  The first is the program's to
        // write and the second is what a theme looks at.
        //
        // No affectsRender on either, as with isMouseOver: disabling a window
        // would otherwise redraw every panel in it, and a panel looks the same.
        PropertyMetadata enabledMeta;
        enabledMeta.defaultValue = Value(true);
        enabledMeta.onPropertyChanged ~= &enabledChanged;

        enabledProperty = Property.register("enabled", getRtti!bool(), getRtti!Element(), enabledMeta);

        PropertyMetadata isEnabledMeta;
        isEnabledMeta.defaultValue = Value(true);

        isEnabledKey = Property.registerReadOnly("isEnabled", getRtti!bool(), getRtti!Element(), isEnabledMeta);

        // What is not on the screen has no business with the mouse or the
        // keyboard, so whoever holds them has to be looked at again.
        PropertyMetadata shownMeta;
        shownMeta.onPropertyChanged ~= &reachChanged;
        visibleProperty.overrideMetadata(getRtti!Element(), shownMeta);
        isHitTestVisibleProperty.overrideMetadata(getRtti!Element(), shownMeta);

        PropertyMetadata fadedMeta;
        fadedMeta.onPropertyChanged ~= &opacityChanged;
        opacityProperty.overrideMetadata(getRtti!Element(), fadedMeta);

        // Space the element keeps clear around itself, and therefore part of
        // what it costs its parent: a margin changes the answer measure gives,
        // not merely where arrange puts things.
        PropertyMetadata marginMeta;
        marginMeta.defaultValue = Value(Thickness.init);
        marginMeta.affectsMeasure = true;

        marginProperty = Property.register("margin", getRtti!Thickness(), getRtti!Element(), marginMeta);

        // Bounds on the size, as plain numbers rather than as the set-or-unset
        // that Width and Height need.  Absence has a number here: 0 is what
        // max() ignores and infinity is what min() ignores, so a bound nobody
        // gave takes part in the arithmetic and changes nothing.  That is what
        // NaN could not do, which is the whole reason Width is different.
        //
        // The infinity stops here.  Only Width and Height reach the platform,
        // and only they are cast to int on the way; nothing writes a bound
        // into either, and nothing should start.
        PropertyMetadata minMeta;
        minMeta.defaultValue = Value(0.0f);
        minMeta.affectsMeasure = true;

        PropertyMetadata maxMeta;
        maxMeta.defaultValue = Value(float.infinity);
        maxMeta.affectsMeasure = true;

        minWidthProperty  = Property.register("minWidth",  getRtti!float(), getRtti!Element(), minMeta);
        minHeightProperty = Property.register("minHeight", getRtti!float(), getRtti!Element(), minMeta);
        maxWidthProperty  = Property.register("maxWidth",  getRtti!float(), getRtti!Element(), maxMeta);
        maxHeightProperty = Property.register("maxHeight", getRtti!float(), getRtti!Element(), maxMeta);

        // Alignment moves an element inside room it has already been granted
        // and never changes how much it asks for, so it is the cheaper of the
        // two invalidations.
        PropertyMetadata horizontalMeta;
        horizontalMeta.defaultValue = Value(HorizontalAlignment.stretch);
        horizontalMeta.affectsArrange = true;

        PropertyMetadata verticalMeta;
        verticalMeta.defaultValue = Value(VerticalAlignment.stretch);
        verticalMeta.affectsArrange = true;

        horizontalAlignmentProperty = Property.register("horizontalAlignment",
            getRtti!HorizontalAlignment(), getRtti!Element(), horizontalMeta);
        verticalAlignmentProperty = Property.register("verticalAlignment",
            getRtti!VerticalAlignment(), getRtti!Element(), verticalMeta);

        sizeChangedEvent = RoutedEvent.register("onSizeChanged", RoutingStrategy.direct, getRtti!Element());
    }

    static immutable(Property) paletteProperty;
    static immutable(Property) themeProperty;
    static immutable(Property) widthProperty;
    static immutable(Property) heightProperty;
    static immutable(Property) marginProperty;
    static immutable(Property) minWidthProperty;
    static immutable(Property) minHeightProperty;
    static immutable(Property) maxWidthProperty;
    static immutable(Property) maxHeightProperty;
    static immutable(Property) horizontalAlignmentProperty;
    static immutable(Property) verticalAlignmentProperty;
    static immutable(Property) focusableProperty;
    static immutable(Property) isTabStopProperty;
    static immutable(Property) enabledProperty;
    static immutable(RoutedEvent) sizeChangedEvent;

   /**
    * The size arrange settled on, as read-only properties.  They are what the
    * element is; width and height are only what it asked to be.
    */
    static @property immutable(Property) actualWidthProperty() pure nothrow
    {
        return actualWidthKey.property;
    }

    /// ditto
    static @property immutable(Property) actualHeightProperty() pure nothrow
    {
        return actualHeightKey.property;
    }

   /**
    * Whether the pointer is over this element or over anything inside it.
    *
    * True for every element between the one under the pointer and the root, so
    * a container knows the mouse is somewhere in it without watching each of
    * its children.  That is what makes it the thing a control's appearance
    * hangs off: a button stays lit while the pointer is over its label.
    *
    * Read-only, and the key never leaves this class: the pointer's position is
    * something the framework knows and user code reports on, never the other
    * way round.
    */
    static @property immutable(Property) isMouseOverProperty() pure nothrow
    {
        return isMouseOverKey.property;
    }

    /// ditto
    @property bool isMouseOver() const
    {
        return getValue(isMouseOverProperty).get!bool;
    }

   /**
    * The colours to paint with here and in everything inside of this element, or
    * null as long as nobody has said: the ones of the theme, for whatever is in a
    * window.
    *
    * A palette given to an element is laid over the one from above.  It names the
    * colours that are to be different, and what comes back from here has the others
    * as well.  Null takes nothing over and leaves things as they are.
    */
    @property Palette palette() const
    {
        return getValue(paletteProperty).get!Palette;
    }

    /// ditto
    @property void palette(Palette value)
    {
        setValue(paletteProperty, Value(value));
    }

   /**
    * What this element and everything inside of it look like as long as nobody says
    * otherwise: the theme it was given or the one from above, which for a window is
    * Theme.current.
    *
    * With a theme come its colours, so a dark corner in a light window is a panel
    * with a theme of its own.  Null is none: whatever is in there draws itself.
    */
    @property Theme theme() const
    {
        return getValue(themeProperty).get!Theme;
    }

    /// ditto
    @property void theme(Theme value)
    {
        setValue(themeProperty, Value(value));
    }

   /**
    * Whether this element can take the keyboard at all.
    *
    * Off by default and turned on by the things that are worth typing into --
    * a plain Element is a piece of structure, and structure does not take
    * keys.  Turning it off on something that has the keyboard does not take it
    * away; what it stops is the next attempt to give it.
    */
    @property bool focusable() const
    {
        return getValue(focusableProperty).get!bool;
    }

    /// ditto
    @property void focusable(bool value)
    {
        setValue(focusableProperty, Value(value));
    }

   /**
    * Whether the walk from key to key stops here.
    *
    * Separate from focusable because the two really are different: this is
    * about the tour Tab takes, not about whether the element can be typed
    * into.  Something reachable by clicking but skipped by Tab sets this
    * false; something Tab cannot reach because it takes no keys at all is not
    * focusable in the first place.
    */
    @property bool isTabStop() const
    {
        return getValue(isTabStopProperty).get!bool;
    }

    /// ditto
    @property void isTabStop(bool value)
    {
        setValue(isTabStopProperty, Value(value));
    }

   /**
    * Whether the keyboard is on this element.
    *
    * True on exactly one element of a window at a time, and on none of its
    * ancestors -- unlike IsMouseOver, which is true all the way up.  The two
    * differ because the questions do: the pointer is somewhere, and everything
    * containing that somewhere contains it, whereas the keyboard is *at* one
    * element and nowhere else.  What a container wants instead is
    * IsFocusWithin, which does not exist yet.
    *
    * Read-only, and the key never leaves this class: which element has the
    * keyboard is the window's to decide, and focus() is how to ask.
    */
    static @property immutable(Property) isFocusedProperty() pure nothrow
    {
        return isFocusedKey.property;
    }

    /// ditto
    @property bool isFocused() const
    {
        return getValue(isFocusedProperty).get!bool;
    }

   /**
    * Whether the element should show that it has the keyboard, with a ring round
    * it or however else.
    *
    * Only when it was the keyboard that brought it here: somebody walking the
    * window with Tab has to see where they are, and somebody clicking a button
    * knows.  A focus that the program moves counts as whichever of the two was
    * used last.  False whenever isFocused is.
    */
    static @property immutable(Property) isFocusVisibleProperty() pure nothrow
    {
        return isFocusVisibleKey.property;
    }

    /// ditto
    @property bool isFocusVisible() const
    {
        return getValue(isFocusVisibleProperty).get!bool;
    }

   /**
    * Whether an Enter pressed now would come to this element and be acted upon.
    *
    * That is the element with the keyboard if it takes Enter for itself, as any
    * button does, and otherwise the default button of the window.  At most one
    * element of a window at a time, and none while the window is not the one
    * being typed into.
    *
    * What a theme marks the button by that Enter is going to press.  In WPF
    * IsDefaulted is false on a button that has the keyboard; here it is true, so
    * the mark follows the keyboard from button to button as it does in the
    * dialogs of Windows.
    *
    * Read-only: `isDefault` of a button is how to be chosen.
    */
    static @property immutable(Property) isDefaultedProperty() pure nothrow
    {
        return isDefaultedKey.property;
    }

    /// ditto
    @property bool isDefaulted() const
    {
        return getValue(isDefaultedProperty).get!bool;
    }

   /**
    * Whether the element may be used, as far as it is itself concerned.
    *
    * False switches it off along with everything in it: the mouse and the
    * keyboard pass it by, whatever it was holding of either is taken away, and
    * Tab, Enter and Escape look elsewhere.  It stays where it is and is still
    * drawn, and what is under it still cannot be clicked through it.
    *
    * It says what this element was told and nothing about where it sits: inside
    * a panel that is switched off it goes on being true, and takes effect again
    * when the panel is switched on.  isEnabled is what comes of the two.
    */
    @property bool enabled() const
    {
        return getValue(enabledProperty).get!bool;
    }

    /// ditto
    @property void enabled(bool value)
    {
        setValue(enabledProperty, Value(value));
    }

   /**
    * Whether the element can be used where it is now: `enabled`, and so is
    * everything it sits in.
    *
    * What a theme greys things out by, and what the input code asks.  Read-only
    * because it is an answer; `enabled` is how to change it.
    */
    static @property immutable(Property) isEnabledProperty() pure nothrow
    {
        return isEnabledKey.property;
    }

    /// ditto
    @property bool isEnabled() const pure nothrow @nogc
    {
        return _isEnabled;
    }

   /**
    * The width this element asks for, or NaN when it asks for none.
    *
    * Unset is the ordinary state and the useful one: it means "size me to my
    * content" and leaves the decision with the layout.  Assigning a width
    * takes the decision away -- the element then insists on exactly this much,
    * whatever its content would have needed.  clearValue(widthProperty) hands
    * it back.
    *
    * Absence is stored as an empty Value rather than as NaN, so a width that
    * was never set cannot slip into arithmetic and quietly poison a whole
    * subtree of sums.  NaN appears only here, at the boundary where a float
    * has to be returned; layout asks isWidthSet and never reads this.
    */
    @property float width() const
    {
        auto value = getValue(widthProperty);
        return value.empty ? float.nan : value.get!float;
    }

    /// ditto
    @property void width(float value)
    {
        setValue(widthProperty, Value(value));
    }

    /// ditto
    @property float height() const
    {
        auto value = getValue(heightProperty);
        return value.empty ? float.nan : value.get!float;
    }

    /// ditto
    @property void height(float value)
    {
        setValue(heightProperty, Value(value));
    }

   /**
    * The space this element keeps clear around itself.
    *
    * It is part of what the element costs: measure takes it out of the room on
    * offer and puts it back onto the answer, so a parent adding its children
    * up is adding up the space they occupy and the space they insist on
    * keeping empty.
    */
    @property Thickness margin() const
    {
        return getValue(marginProperty).get!Thickness;
    }

    /// ditto
    @property void margin(Thickness value)
    {
        setValue(marginProperty, Value(value));
    }

   /**
    * Bounds on how small and how large the element may end up.
    *
    * Unlike width these are plain numbers with no unset state, because
    * absence already has one: a minimum of zero and a maximum of infinity take
    * part in the arithmetic and change nothing.  Width has to distinguish
    * "none given" from a number because NaN would spread through sums; a bound
    * is never summed, only ever compared, so it does not.
    *
    * A minimum outranks a maximum when the two contradict each other, rather
    * than leaving a range nothing can satisfy.
    */
    @property float minWidth() const
    {
        return getValue(minWidthProperty).get!float;
    }

    /// ditto
    @property void minWidth(float value)
    {
        setValue(minWidthProperty, Value(value));
    }

    /// ditto
    @property float minHeight() const
    {
        return getValue(minHeightProperty).get!float;
    }

    /// ditto
    @property void minHeight(float value)
    {
        setValue(minHeightProperty, Value(value));
    }

    /// ditto
    @property float maxWidth() const
    {
        return getValue(maxWidthProperty).get!float;
    }

    /// ditto
    @property void maxWidth(float value)
    {
        setValue(maxWidthProperty, Value(value));
    }

    /// ditto
    @property float maxHeight() const
    {
        return getValue(maxHeightProperty).get!float;
    }

    /// ditto
    @property void maxHeight(float value)
    {
        setValue(maxHeightProperty, Value(value));
    }

   /**
    * Where the element sits in the room its parent gave it.
    *
    * Stretch, the default, means the element takes the room; anything else
    * means it takes the size it asked for and sits somewhere in what it was
    * offered.
    */
    @property HorizontalAlignment horizontalAlignment() const
    {
        return getValue(horizontalAlignmentProperty).get!HorizontalAlignment;
    }

    /// ditto
    @property void horizontalAlignment(HorizontalAlignment value)
    {
        setValue(horizontalAlignmentProperty, Value(value));
    }

    /// ditto
    @property VerticalAlignment verticalAlignment() const
    {
        return getValue(verticalAlignmentProperty).get!VerticalAlignment;
    }

    /// ditto
    @property void verticalAlignment(VerticalAlignment value)
    {
        setValue(verticalAlignmentProperty, Value(value));
    }

   /**
    * Whether a width of its own was set on this element.  The question layout
    * asks, and the honest form of "is width NaN".
    */
    @property bool isWidthSet() const
    {
        return !getValue(widthProperty).empty;
    }

    /// ditto
    @property bool isHeightSet() const
    {
        return !getValue(heightProperty).empty;
    }

   /**
    * The size this element was last arranged at.
    */
    @property float actualWidth() const
    {
        return getValue(actualWidthProperty).get!float;
    }

    /// ditto
    @property float actualHeight() const
    {
        return getValue(actualHeightProperty).get!float;
    }

   /**
    * Raised after arrange has given this element a size different from the one
    * it had.  A direct routed event: a parent resizing does not mean a child
    * did, so there is nothing to bubble.
    */
    @event @property auto onSizeChanged()
    {
        return routedAccessor(this, sizeChangedEvent);
    }

   /**
    * The element this one has been put into, or null for one that is in nothing:
    * the root of a tree, and what a template has made.
    */
    @property inout(Element) parent() inout pure nothrow @nogc
    {
        return _parent;
    }

    /// The same, as the layer below knows it.
    override @property inout(Element) logicalParent() inout
    {
        return _parent;
    }

    /// The element that shows this one, or null when none does.
    override @property Element visualParent() pure nothrow @nogc
    {
        return _visualParent;
    }

   /**
    * The element above this one, or null at the top: the one that shows it or,
    * as long as nobody does, the one it is in.
    *
    * It is what events go up by, and where inherited values, styles and being
    * disabled come from.
    */
    final override @property inout(Element) above() inout pure nothrow @nogc
    {
        return _visualParent !is null ? _visualParent : _parent;
    }

   /**
    * The topmost ancestor; the element itself when there is nothing above it.
    */
    @property Element root() pure nothrow @nogc
    {
        Element e = this;
        while (e.above !is null)
            e = e.above;
        return e;
    }

   /**
    * Number of elements put into this one: none, if it is not a container.
    *
    * An override goes with one of logicalChildren: the two answer for the same
    * children.  This one is separate only because it can answer without
    * building anything.
    */
    @property size_t childCount() const pure nothrow @nogc
    {
        return 0;
    }

   /**
    * The elements put into this one, wherever it keeps them: a read-only,
    * indexable forward range.
    *
    * **This is the one place that knows.** A Panel keeps its children in a
    * collection and a ContentControl keeps a single one, and everything that
    * walks the tree -- layout, drawing, the mouse, the Tab key -- asks here or
    * at visualChildren, which is the same unless somebody says otherwise.  A
    * container overrides this together with childCount and detachChild, and
    * nothing that walks it has to be told.
    *
    * The view is a snapshot: structural changes made after obtaining it are
    * not reflected in it.  A layout pass depends on that.  Arranging a child
    * raises its onSizeChanged, a handler is free to take a sibling out, and a
    * walk over the live children would then step over an element that nobody
    * has placed yet.
    */
    @property ChildrenView logicalChildren()
    {
        return ChildrenView.init;
    }

    /// The child element at the specified index.
    Element childAt(size_t index)
    {
        return logicalChildren[index];
    }

   /**
    * The elements this one shows, in the order they are drawn in: what has been
    * put into it, unless it was made to look otherwise.  A snapshot as well.
    *
    * This is what to lay out.  An override answers for exactly those children
    * that were adopted with Link.visual.
    */
    @property ChildrenView visualChildren()
    {
        return logicalChildren;
    }

   /**
    * Removes this element from its parent, whatever the parent keeps it in.
    * Does nothing for one that has none, be it because a template has made it.
    */
    void detach()
    {
        if (_parent !is null)
            _parent.detachChild(this);
    }

   /**
    * Registers a handler for a routed event on this element.
    *
    * Params:
    *     event = The routed event to listen for
    *     handler = Callback invoked when the event's route passes this element
    *     handledEventsToo = Invoke the handler even for events already
    *                        marked as handled
    */
    void addEventHandler(immutable(RoutedEvent) event, RoutedEventHandler handler, bool handledEventsToo = false)
    in {
        assert(event !is null);
        assert(handler !is null);
    }
    do {
        _handlers[event.id] ~= HandlerEntry(handler, handledEventsToo);
    }

   /**
    * Removes one registration of the handler for the event.  Does nothing
    * when the handler is not registered.
    */
    void removeEventHandler(immutable(RoutedEvent) event, RoutedEventHandler handler)
    in {
        assert(event !is null);
    }
    do {
        auto list = event.id in _handlers;
        if (list is null)
            return;

        foreach (i, entry; *list)
        {
            if (entry.handler == handler)
            {
                *list = (*list)[0 .. i] ~ (*list)[i + 1 .. $];
                return;
            }
        }
    }

   /**
    * Raises a routed event from this element.
    *
    * The route is captured before any handler runs, so tree mutations made
    * by handlers do not affect it: direct invokes this element's handlers
    * only, bubble walks from here up to the root, tunnel walks from the
    * root down to here.
    *
    * Out of a template the event comes from the control the template was built
    * for: see RoutedEventArgs.source.
    */
    void raiseEvent(RoutedEventArgs args)
    in {
        assert(args !is null);
    }
    do {
        args.initializeRoute(this);

        if (args.routedEvent.routingStrategy == RoutingStrategy.direct)
        {
            invokeLocalHandlers(args);
            return;
        }

        static struct Stop
        {
            Element element;
            Element source;
        }

        auto route = [Stop(this, this)];
        Element source = this;

        foreach (ancestor; ancestors)
        {
            if (source.templateOwner is ancestor)
                source = ancestor;

            route ~= Stop(ancestor, source);
        }

        void pass(ref Stop stop)
        {
            args.showSource(stop.source);
            stop.element.invokeLocalHandlers(args);
        }

        if (args.routedEvent.routingStrategy == RoutingStrategy.bubble)
        {
            foreach (ref stop; route)
                pass(stop);
        }
        else
        {
            foreach_reverse (ref stop; route)
                pass(stop);
        }
    }

   /**
    * Whether this element is a (transitive) ancestor of the given one.
    * An element is not considered its own ancestor.
    */
    final bool isAncestorOf(scope const(Element) descendant) const pure nothrow @nogc
    {
        // Recursion instead of a loop: a const class reference cannot be
        // rebound, so walking the chain iteratively would need Rebindable.
        if (descendant is null || descendant.above is null)
            return false;
        if (descendant.above is this)
            return true;
        return isAncestorOf(descendant.above);
    }

   /**
    * Whether this element is a (transitive) descendant of the given one.
    */
    final bool isDescendantOf(scope const(Element) ancestor) const pure nothrow @nogc
    {
        return ancestor !is null && ancestor.isAncestorOf(this);
    }

   /**
    * Forward range over everything above this element, from the nearest to the
    * tree root.
    */
    auto ancestors() pure nothrow @nogc
    {
        return AncestorRange(above);
    }

   /**
    * Input range over everything this element is an ancestor of, in depth-first
    * pre-order (children visited left to right) and so with what a template has
    * made.  Excludes the element itself.  The tree must not be mutated while
    * iterating.
    */
    auto descendants()
    {
        DescendantRange r;
        r.push(this);
        return r;
    }

   /**
    * Measures the element against the space the parent can offer, leaving the
    * answer in desiredSize.
    *
    * The margin comes out of what is offered and goes back onto the answer:
    * the parent pays for it either way, so it belongs in the price.  Width,
    * Height and the bounds fold into one range per axis, and it is that range
    * rather than the raw offer that the content is measured against -- an
    * element told to be 200 wide is measured against 200, so its content
    * arranges itself for the width it will really get.
    *
    * availableSize may be infinite on an axis, and a parent that wants to know
    * what a child would like unprompted is expected to say so that way rather
    * than by naming a large number.  Nothing infinite comes back out.  arrange
    * is the opposite: a rectangle is a place, and a place is never infinite.
    *
    * What comes back is also never larger than what was offered, so a parent
    * adding its children up is adding up sizes that fit in the room it has.
    * What the element really wanted is not lost -- unclippedDesiredSize keeps
    * it, and arrange goes back to it.
    */
    final void measure(Size availableSize)
    {
        // Clean, and asked the same question as last time: the answer cannot
        // have changed, so the subtree below is not asked again either.  This
        // is what makes a layout pass cost the dirty part of the tree rather
        // than the whole of it.
        if (!_measureDirty && availableSize == _previousConstraint)
            return;

        // The question is recorded before it is answered, so that a measure
        // reached again from inside measureOverride sees the one in flight.
        _previousConstraint = availableSize;

        // A new answer has to be placed anew, even where the rectangle turns
        // out to be the one the element already has: how big it ends up there
        // depends on what is worked out below.  The mark alone, with nothing
        // queued -- whoever is measuring this is about to arrange it, and the
        // top of a pass was put in the queue by what invalidated it.
        _arrangeDirty = true;

        // A collapsed element asks for nothing and asks its children nothing --
        // measureOverride is what would reach them, and it is not called.
        //
        // Everything below is skipped with it, the bounds included: a MinWidth
        // is a floor under a size that exists, and this element has no size to
        // put a floor under.  The margin goes the same way, since what a parent
        // pays for something that is not there is nothing.
        //
        // Coming back is not a special case: visible carries affectsMeasure, so
        // turning it on marks this dirty, and a dirty element is measured again
        // even against the constraint it was last given.
        if (!visible)
        {
            _unclippedDesiredSize = Size(0, 0);
            _desiredSize = Size(0, 0);
            _measureDirty = false;
            return;
        }

        prepareToMeasure();

        immutable m = margin;

        // A margin wider than the room on offer would leave a negative amount,
        // which is not a size anything can be measured against.
        auto constraint = Size(notBelowZero(availableSize.width  - m.horizontal),
                               notBelowZero(availableSize.height - m.vertical));

        immutable limits = MinMax(this);

        constraint.width  = atLeast(atMost(constraint.width,  limits.maxWidth),  limits.minWidth);
        constraint.height = atLeast(atMost(constraint.height, limits.maxHeight), limits.minHeight);

        immutable measured = measureOverride(constraint);

        assert(measured.width < float.infinity && measured.height < float.infinity,
               "measureOverride must answer with a finite size even when it was "
               ~ "offered an infinite one: infinity is the question, never the answer.");

        // What the content really needs, before anything above has a say.  The
        // margin is excluded, so this lines up directly with the slot-less-
        // margin that arrange works in.
        _unclippedDesiredSize = Size(atLeast(measured.width,  limits.minWidth),
                                     atLeast(measured.height, limits.minHeight));

        // The margin goes back on before the answer leaves.  Kept as bare
        // floats between the two clamps, because a negative margin can drive
        // either below zero in between and flooring too early would hide its
        // effect on the cap against what was offered.
        auto totalWidth  = atMost(_unclippedDesiredSize.width,  limits.maxWidth)  + m.horizontal;
        auto totalHeight = atMost(_unclippedDesiredSize.height, limits.maxHeight) + m.vertical;

        totalWidth  = atMost(totalWidth,  availableSize.width);
        totalHeight = atMost(totalHeight, availableSize.height);

        _desiredSize = Size(notBelowZero(totalWidth), notBelowZero(totalHeight));
        _measureDirty = false;
    }

   /**
    * Places the element in the rectangle the parent settled on and records the
    * outcome in actualWidth, actualHeight and arrangedRect.
    *
    * The rectangle handed in is the slot, not the answer.  The margin comes
    * out of it, the alignment decides where in what is left the element sits,
    * and arrangedRect is where it ended up.  The slot is kept privately,
    * because it and not the placement is what a second arrange has to be
    * given.
    *
    * finalRect is always a real rectangle.  Unlike measure, arrange is never
    * handed infinity: a place to be is not a question.
    *
    * Raises onSizeChanged when the outcome differs from the last one, after
    * the children have been arranged -- so a handler looks at a subtree that
    * has already taken its new shape, not one halfway there.
    */
    final void arrange(Rect finalRect)
    in {
        assert(finalRect.width < float.infinity && finalRect.height < float.infinity,
               "arrange is given a place, and a place is never infinite.  A parent "
               ~ "that wants to know how big a child would like asks measure instead.");
    }
    do {
        // Clean, and into the same rectangle: nothing to do, children included.
        //
        // Both halves are needed.  "Clean" alone would skip an element being
        // moved somewhere new, which is most of what arranging is; the same
        // rectangle alone would skip one whose content changed underneath it.
        //
        // What makes this safe is that measure() sets _arrangeDirty whenever
        // it works out a new answer: an element whose measure went stale
        // cannot slip out of arrange at the rectangle it already had, not even
        // if it was arranged once more in between by the answer it had before.
        if (!_arrangeDirty && finalRect == _arrangeSlot)
            return;

        // Clean, and only the place is another one.  The children are placed in the
        // space of this element, which comes along, so they stay as they are.  This
        // is what scrolling is, and what happens to every row below one that grew.
        immutable isMoveOnly = !_arrangeDirty && finalRect.width == _arrangeSlot.width
                                              && finalRect.height == _arrangeSlot.height;

        // Cleared before the work and not after it.  Arranging a child raises
        // its onSizeChanged, and the handler may take a sibling out or give
        // one another size; that invalidates this element while it is still
        // walking its children, some of them already placed by numbers that
        // have just changed.  Clearing the mark on the way out would wipe that
        // request along with the one being answered, and the children would
        // keep their old places until something else came along.  Left
        // standing, it is answered before the pass is over.
        //
        // An arrangeOverride that throws has placed nothing for certain, so
        // the element is out of date again.
        _arrangeDirty = false;
        scope (failure) _arrangeDirty = true;

        immutable previous = Size(actualWidth, actualHeight);

        _arrangeSlot = finalRect;

        immutable m = margin;
        immutable client = Size(notBelowZero(finalRect.width  - m.horizontal),
                                notBelowZero(finalRect.height - m.vertical));

        Size arrangeSize = client;

        // A slot too small is not made to fit by squeezing.  The element takes
        // the room it said it needed and overflows; a squeezed element is wrong
        // and says nothing about it.  What is *seen* of the overflow is settled
        // below by the layout clip -- the element keeps its size and shows only
        // where there was room, which is how the two halves of this rule fit
        // together.
        arrangeSize.width  = atLeast(arrangeSize.width,  _unclippedDesiredSize.width);
        arrangeSize.height = atLeast(arrangeSize.height, _unclippedDesiredSize.height);

        // Stretch is the only alignment that means "take the room".  Every
        // other one means "take the size you asked for and sit somewhere in
        // it" -- and the size it asked for is the unclipped one, because the
        // clipped one is what the parent could spare rather than what was
        // wanted.
        if (horizontalAlignment != HorizontalAlignment.stretch)
            arrangeSize.width = _unclippedDesiredSize.width;
        if (verticalAlignment != VerticalAlignment.stretch)
            arrangeSize.height = _unclippedDesiredSize.height;

        immutable limits = MinMax(this);

        // A maximum caps stretching; it does not cut the element below what its
        // content needs.  A MaxWidth smaller than the content is a limit on how
        // far the element may be pulled, not a promise to hide part of it.
        arrangeSize.width  = atMost(arrangeSize.width,
                                    atLeast(limits.maxWidth,  _unclippedDesiredSize.width));
        arrangeSize.height = atMost(arrangeSize.height,
                                    atLeast(limits.maxHeight, _unclippedDesiredSize.height));

        // A collapsed element is given no size and its children are not placed:
        // arrangeOverride is what would place them, and it is not called.
        //
        // What is *not* skipped is everything below.  The rectangle this element
        // is leaving still has to be repainted, and that is the whole of what
        // makes something vanish from the screen rather than merely stop being
        // drawn into it.
        immutable arranged = isMoveOnly ? previous
                           : visible    ? arrangeOverride(arrangeSize) : Size(0, 0);

        immutable vacated = _arrangedRect;

        // Placed at the slot's own corner rather than wherever the alignment
        // would centre an empty rectangle.  Both are empty and neither can be
        // seen or hit; this one is the one that reads as "nothing here".
        _arrangedRect = visible
            ? Rect(finalRect.x + m.left + horizontalOffset(horizontalAlignment, client.width,  arranged.width),
                   finalRect.y + m.top  + verticalOffset(verticalAlignment,     client.height, arranged.height),
                   arranged.width,
                   arranged.height)
            : Rect(finalRect.x, finalRect.y, 0, 0);

        // The layout clip: the room the parent actually granted, in this
        // element's own space, kept only when the element outgrew it.
        //
        // **This is the other half of "a slot too small is not made to fit by
        // squeezing".** Refusing to squeeze is what puts an element outside the
        // room it was given; without this it would then be drawn there, across
        // whatever the parent has beside it -- a button's caption written over
        // the panel next door.  The element keeps the size it said it needed,
        // and what is seen of it is what fits.  WPF calls this the layout clip
        // and arrives at it the same way.
        //
        // Only what the parent granted is cut by.  A visual drawing outside its
        // own bounds on purpose -- a shadow, a focus ring -- is still drawn, as
        // long as its element fitted; clipToBounds is the separate question of
        // whether a visual holds its own drawing in.
        immutable formerClip = _layoutClip;

        _layoutClipped = visible
                      && (arranged.width > client.width || arranged.height > client.height);
        _layoutClip = Rect.init;

        if (_layoutClipped)
            _layoutClip = Rect(finalRect.x + m.left - _arrangedRect.x,
                               finalRect.y + m.top  - _arrangedRect.y,
                               client.width, client.height);

        setValue(actualWidthKey,  Value(arranged.width));
        setValue(actualHeightKey, Value(arranged.height));

        // An element that ended up somewhere new has to be drawn there, and
        // the place it left has to be drawn without it.  Guarded on something
        // actually changing: a pass that put it back where it was has nothing to
        // repaint, and asking anyway would keep the queue busy every frame.
        if (_arrangedRect != vacated || _layoutClip != formerClip)
            invalidateVisual();

        if (arranged.width != previous.width || arranged.height != previous.height)
            raiseEvent(new SizeChangedEventArgs(sizeChangedEvent, previous, arranged));
    }

   /**
    * The size this element asked for at the last measure.
    */
    @property Size desiredSize() const pure nothrow @nogc
    {
        return _desiredSize;
    }

   /**
    * What the content needed at the last measure, before the room on offer was
    * allowed to cut it down, and without the margin.
    *
    * desiredSize is what the parent is told, and it is capped at what the
    * parent offered so that a panel adding its children up adds up sizes that
    * fit.  This is the number that got capped.  It is what arrange goes back
    * to when the element is not being stretched, which is why an element that
    * does not fit overflows its slot rather than being squeezed into it.
    */
    @property Size unclippedDesiredSize() const pure nothrow @nogc
    {
        return _unclippedDesiredSize;
    }

   /**
    * Whether the measured size is up to date.  False from the moment
    * invalidateMeasure is called until a pass has answered it.
    */
    @property bool isMeasureValid() const pure nothrow @nogc
    {
        return !_measureDirty;
    }

    /// ditto
    @property bool isArrangeValid() const pure nothrow @nogc
    {
        return !_arrangeDirty;
    }

   /**
    * Marks the measured size as out of date, and the placement with it: a size
    * that has to be worked out again has to be placed again.
    *
    * Travels up the tree, because a child that may want a different size
    * changes what its parent wants.  The walk stops at the first ancestor
    * already marked -- whatever marked it walked the rest of the chain then --
    * which is what keeps invalidating a whole subtree linear rather than
    * quadratic.
    */
    void invalidateMeasure()
    {
        immutable wasDirty = _measureDirty;
        _measureDirty = true;

        // Registered every time, not only on the way from valid to invalid.
        // Being marked and being queued are two different things: a pass that
        // failed leaves elements marked with nothing queued, and an element
        // that could not put itself back would never be laid out again.  A
        // repeat entry costs an array slot and is skipped in a comparison.
        if (auto manager = layoutManager)
            manager.enqueueMeasure(this);

        invalidateArrange();

        // The walk up is what stays guarded: an ancestor already marked was
        // walked past when it was marked, so stopping there keeps invalidating
        // a subtree linear rather than quadratic.  Nothing is lost by it, since
        // the pass climbs to the top of the marked chain before it starts.
        if (!wasDirty && _visualParent !is null)
            _visualParent.invalidateMeasure();
    }

   /**
    * Marks the placement as out of date, leaving the measured size alone.
    *
    * Unlike measure this does not travel: where a child ends up does not
    * change where its parent is.
    */
    void invalidateArrange()
    {
        _arrangeDirty = true;

        if (auto manager = layoutManager)
            manager.enqueueArrange(this);
    }

   /**
    * Settles whatever layout is outstanding now, instead of waiting for the
    * pass the dispatcher has queued.
    *
    * Everything out of date on this thread is settled, not this element's
    * subtree alone: an element cannot be sure of its own size while something
    * above it is still undecided.
    *
    * Called from inside a pass this does nothing, because the pass it would
    * start is the one it is being called from.
    */
    final void updateLayout()
    {
        verifyAccess();

        if (auto manager = layoutManager)
            manager.updateLayout();
    }

   /**
    * Scrolls to this element, or to a region of it in its own space, whatever it is in
    * that scrolls and however many of those there are.
    *
    * It goes the shortest way: something that is seen already moves nothing, and
    * anything else comes to the edge that is nearer to it.  All of the element is also
    * what it draws around itself, a frame or a shadow.
    *
    * This happens with the next layout, when it is known where everything is, so it can
    * be asked for an element that has just been added:
    * ---
    * list.children.add(row);
    * row.bringIntoView();
    * ---
    */
    final void bringIntoView()
    {
        verifyAccess();

        if (auto manager = layoutManager)
            manager.enqueueReveal(this, Rect.init, false);
    }

    /// ditto
    final void bringIntoView(Rect region)
    {
        verifyAccess();

        if (auto manager = layoutManager)
            manager.enqueueReveal(this, region, true);
    }

   /**
    * Measures this element as the top of a layout pass -- the highest one that
    * is out of date, with nothing above it left to say how much room there is.
    *
    * The last question it was asked is the best answer available: whatever
    * space its parent offered before is the space it still has, or the parent
    * would be out of date too and the pass would have started higher up.
    *
    * An element whose size is dictated from outside the tree overrides this to
    * say where its room really comes from.  Window does, because the platform
    * tells it; a popup or an adorner layer would for the same reason.
    */
    void measureAsRoot()
    {
        measure(_previousConstraint);
    }

    /// ditto
    void arrangeAsRoot()
    {
        arrange(_arrangeSlot);
    }

    /// The visual children, as the drawing asks for them.
    final override @property size_t visualChildCount()
    {
        return visualChildren.length;
    }

    /// ditto
    final override Visual visualChild(size_t index)
    {
        return visualChildren[index];
    }

   /**
    * The room the last arrange granted this element, when it did not fit in it.
    *
    * Written by arrange, which is the only thing that knows both the slot and
    * what the element made of it.  See the comment there for why an element
    * that does not fit is placed outside its room rather than squeezed into it,
    * and therefore why there is something to hold it to.
    */
    override bool layoutClip(out Rect region)
    {
        region = _layoutClip;
        return _layoutClipped;
    }

   /**
    * Asks for every mouse event to come here until the capture is given up,
    * wherever the pointer actually is.
    *
    * What a button needs to survive being pressed, dragged off itself and
    * released somewhere else: without it the release lands on whatever is
    * under the pointer and the button is never told it is no longer pressed.
    *
    * Refused for an element that is not enabled or not on the screen, and taken
    * away from one that stops being either or leaves the tree.
    *
    * The request travels to the top of the tree, because holding the pointer is
    * something a surface does and an element in no surface cannot do it -- the
    * same shape as repaintAsRoot, and for the same reason: element.d may not
    * name Window.
    *
    * A capture can end without being released here.  The system takes it away
    * when a menu opens, when another window is shown, on a task switch; that is
    * what mouseCaptureLost is for, and an element that undoes its state only in
    * releaseMouseCapture will one day be left holding it.
    */
    void captureMouse()
    {
        root.captureAsRoot(this);
    }

    /// ditto
    void releaseMouseCapture()
    {
        root.releaseCaptureAsRoot(this);
    }

   /**
    * Whether every mouse event is coming here at the moment.
    *
    * A plain flag rather than a property: nothing styles on it, and the
    * elements that read it are the ones that asked for it.  It becomes a
    * read-only property the day a template wants to.
    */
    @property bool isMouseCaptured() const pure nothrow @nogc
    {
        return _mouseCaptured;
    }

   /**
    * Asks for the keyboard, and says whether it was given.
    *
    * The same shape as captureMouse and for the same reason: which element the
    * typing goes to is something a surface decides, so the request travels to
    * the top of the tree and Window answers it.  An element in no window has
    * nowhere to ask and is refused.
    *
    * Refused for an element that is not focusable, not enabled or not on the
    * screen.  Granted, and cheap, for one that already has the keyboard: the
    * answer is about the state asked for, not about whether anything had to
    * change to reach it.
    */
    bool focus()
    {
        return root.focusAsRoot(this);
    }

   /**
    * Gives the keyboard up, if this element has it.
    *
    * Nothing is focused afterwards, rather than the focus moving somewhere
    * sensible: choosing where it should go instead is a policy, and a policy
    * needs a focus scope to have an opinion.  Calling this on an element that
    * does not have the keyboard does nothing at all.
    */
    void unfocus()
    {
        root.clearFocusAsRoot(this);
    }

   /**
    * Whether an Enter that nothing else claimed should be sent here, and the
    * same for an Escape.
    *
    * A question the surface asks of the tree rather than a registration the
    * element makes, and the difference matters.  An element that registered
    * would have to do it again every time it or any ancestor above it joined a
    * tree -- attaching a panel does not attach its children twice -- and would
    * leave a reference behind in a window it had left.  Asking instead costs
    * one walk of the tree, on a keystroke nobody else wanted, which is nothing.
    *
    * Element answers no to both.  Button answers with IsDefault and IsCancel;
    * anything else with an opinion overrides them, and calls
    * root.settleInputAsRoot(this) when it changes its mind.
    */
    @property bool isDefaultAction() const
    {
        return false;
    }

    /// ditto
    @property bool isCancelAction() const
    {
        return false;
    }

   /**
    * Whether the element does something of its own with an Enter when it has the
    * keyboard, so that the default button does not get it.
    *
    * Nothing is sent or held back by it: it only says beforehand what the
    * element's handling of the key will come to, which is what isDefaulted
    * needs to know.  Overridden and changed like the two above.
    */
    @property bool takesEnter() const
    {
        return false;
    }

   /**
    * The group this element is in for the Tab key, or none if it is a stop of its own.
    *
    * All in the window that answer the same are one stop between them, wherever they are,
    * and it is up to them how the keyboard gets from one to the other: with the arrows,
    * mostly.  Tab comes to the one that answers yes to isTabEntry, or to the first of them
    * if none does, and it goes on from whichever has the keyboard.
    *
    * Both are asked at every Tab, once of each element that is a stop.
    */
    @property TabGroup tabGroup()
    {
        return TabGroup.init;
    }

    /// ditto
    @property bool isTabEntry() const
    {
        return false;
    }

   /**
    * Gives the keyboard to an element below, or takes it back.
    *
    * The default refuses, which is the right answer for a tree with no surface
    * under it: there is no keyboard to give.  Window overrides both.
    */
    bool focusAsRoot(Element target)
    {
        return false;
    }

    /// ditto
    void clearFocusAsRoot(Element target)
    {
    }

   /**
    * Takes or gives up the pointer on behalf of an element below.
    *
    * The default does nothing, which is the right answer for a tree with no
    * surface under it -- there is nothing to hold the pointer with.  Window
    * overrides both.
    */
    void captureAsRoot(Element target)
    {
    }

    /// ditto
    void releaseCaptureAsRoot(Element target)
    {
    }

   /**
    * Brings the input in line with the tree once an element has been enabled or
    * disabled, shown or hidden, or answers one of the questions above in
    * another way: who may no longer have the pointer or the keyboard, and whose
    * the next Enter is.
    *
    * The default does nothing: with no surface under the tree nobody in it has
    * any of these.  Window overrides it.
    */
    void settleInputAsRoot(Element changed)
    {
    }

   /**
    * The same once an element has come into the tree or left it, with everything
    * in it.  Asked on every such occasion, so the answer has to be quick when it
    * makes no difference.
    */
    void attachedAsRoot(Element child)
    {
    }

    /// ditto
    void detachedAsRoot(Element child)
    {
    }

package:
   /*
    * Records that this element is or is not holding the pointer.  Written by
    * the surface that grants it and by nothing else.
    */
    void setMouseCaptured(bool value) pure nothrow @nogc
    {
        _mouseCaptured = value;
    }

   /*
    * Records that the pointer is or is not over this element.
    *
    * The write side of isMouseOver, and the reason the key stays private: the
    * input code in this package is the only thing that knows where the pointer
    * is, and possession of the key is the permission to say so.
    */
    void setMouseOver(bool value)
    {
        setValue(isMouseOverKey, Value(value));
    }

   /*
    * Records that the keyboard is or is not on this element.
    *
    * The write side of isFocused, kept the same way and for the same reason as
    * setMouseOver: the surface decides who has the keyboard, and possession of
    * the key is the permission to say so.
    */
    void setFocused(bool value, bool visible = false)
    {
        // Visible only ever inside of focused, for a handler in between as well.
        if (!value)
            setValue(isFocusVisibleKey, Value(false));

        setValue(isFocusedKey, Value(value));

        if (value)
            setValue(isFocusVisibleKey, Value(visible));
    }

    /// The write side of isDefaulted, the same way.
    void setDefaulted(bool value)
    {
        setValue(isDefaultedKey, Value(value));
    }

   /*
    * The class handlers cherry.ui.input registers for Element, one per mouse
    * event, each doing nothing but calling the hook below it.
    *
    * They exist because a hook is protected and the module that owns the mouse
    * events is not a derived class, so it cannot call one.  Neither side can
    * move to the other, either: input.d already imports this module, and making
    * that mutual with a module constructor on each is the cyclic-dependency
    * abort that happens before main and names neither module.
    *
    * Static, so that taking an address gives a plain function pointer -- what a
    * class handler is.  The call inside is an ordinary virtual dispatch, so
    * what runs is the override.
    */
    static void callHandleMouseDown(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseDown(args);
    }

    /// ditto
    static void callHandleMouseUp(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseUp(args);
    }

    /// ditto
    static void callHandleMouseMove(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseMove(args);
    }

    /// ditto
    static void callHandleMouseWheel(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseWheel(args);
    }

    /// ditto
    static void callHandleMouseEnter(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseEnter(args);
    }

    /// ditto
    static void callHandleMouseLeave(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseLeave(args);
    }

    /// ditto
    static void callHandleMouseCaptureLost(Element sender, RoutedEventArgs args)
    {
        sender.handleMouseCaptureLost(args);
    }

    /// ditto
    static void callHandleKeyDown(Element sender, RoutedEventArgs args)
    {
        sender.handleKeyDown(args);
    }

    /// ditto
    static void callHandleKeyUp(Element sender, RoutedEventArgs args)
    {
        sender.handleKeyUp(args);
    }

    /// ditto
    static void callHandleTextInput(Element sender, RoutedEventArgs args)
    {
        sender.handleTextInput(args);
    }

    /// ditto
    static void callHandleGotFocus(Element sender, RoutedEventArgs args)
    {
        sender.handleGotFocus(args);
    }

    /// ditto
    static void callHandleLostFocus(Element sender, RoutedEventArgs args)
    {
        sender.handleLostFocus(args);
    }

protected:
   /**
    * What this element does about the mouse because of what it is -- as opposed
    * to what somebody asked it to do about the mouse.
    *
    * These run in the class-handler tier: before every handler added to any one
    * element, and skipped once something has marked the event handled.  A
    * control puts its behaviour here instead of subscribing to its own events,
    * so that the behaviour does not stand in the queue that the code using the
    * control subscribes to -- which is what makes an event the control marks
    * handled silence handlers that had every right to run.
    *
    * Override and call super first.  The base does nothing, and that is not a
    * promise about what it will never do.
    *
    * **The parameter is RoutedEventArgs, not MouseEventArgs**, and it has to
    * be: this module cannot name MouseEventArgs without importing the module
    * that imports it, and two module constructors in one import cycle abort the
    * program before main with an error that names neither.  Cast it -- every
    * mouse handler in the framework opens with that cast already.
    *
    * These are registered for Element, so a class handler a derived type
    * registers for itself runs ahead of them: the tier goes derived-first, and
    * a control that has to get in front of the hook entirely can.
    */
    void handleMouseDown(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseUp(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseMove(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseWheel(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseEnter(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseLeave(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleMouseCaptureLost(RoutedEventArgs args)
    {
    }

   /**
    * What this element does about the keyboard because of what it is.
    *
    * The same tier and the same rules as the mouse hooks above: before every
    * handler added to any one element, skipped once the event is handled, and
    * overridden rather than subscribed to.  Cast the args to KeyEventArgs or
    * TextInputEventArgs -- this module cannot name either, for the reason given
    * there.
    *
    * handleKeyDown is where a key becomes an action.  Note that the auto-repeat
    * reaches it too, marked as such in the args -- whether that should count as
    * another press is the control's judgement and nobody else's.
    *
    * handleTextInput is a different question from handleKeyDown and not a
    * refinement of it -- what was typed, after the layout and the modifiers and
    * any dead keys, rather than which key went down.
    *
    * handleLostFocus is the keyboard's mouseCaptureLost: whatever a control
    * started on a key going down, it has to be able to undo when the keyboard
    * leaves before the key comes back up.
    */
    void handleKeyDown(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleKeyUp(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleTextInput(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleGotFocus(RoutedEventArgs args)
    {
    }

    /// ditto
    void handleLostFocus(RoutedEventArgs args)
    {
    }

   /**
    * Puts a repaint request on the layout pass's queue.
    *
    * The layer above knows it wants to be drawn again and deliberately does not
    * know where such a request goes -- see the banner in visual.d for what that
    * separation is worth.  This is where it goes: the same pass that measures
    * and arranges, so that "laid out, then repainted" is true by construction.
    */
    override void enqueueRepaint(Rect region, bool hasRegion)
    {
        auto manager = layoutManager;
        if (manager is null)
            return;

        if (hasRegion)
            manager.enqueueVisual(this, region);
        else
            manager.enqueueVisual(this);
    }

   /**
    * Called before the element is measured, unless it is collapsed: the time for
    * one that is made of others to see to it that they are there.
    */
    void prepareToMeasure()
    {
    }

   /**
    * Measures the content and reports the size it wants.  The default offers
    * every child the whole of the available space and asks for the largest
    * answer back -- a single-cell container, which is what an element with no
    * layout of its own amounts to.  Panels override this.
    *
    * **What is summed is _desiredSize, and it is capped at what was offered.**
    * So a container whose own room is short reports the short number and is
    * granted it, while a child that wanted more grows back to its unclipped
    * size in arrange and hangs outside its parent.  That is deliberate here:
    * this override is reached with a constraint that already has Width and
    * MinWidth/MaxWidth folded into it, so it cannot tell "the offer was small"
    * from "I was told to be this size" -- and answering above the constraint
    * makes an element wider than its own Width, because _unclippedDesiredSize
    * is never capped from above.  A container that must not be squeezed says so
    * itself; Control does.
    */
    Size measureOverride(Size availableSize)
    {
        Size desired;

        foreach (child; visualChildren)
        {
            child.measure(availableSize);

            if (child._desiredSize.width > desired.width)
                desired.width = child._desiredSize.width;
            if (child._desiredSize.height > desired.height)
                desired.height = child._desiredSize.height;
        }

        return desired;
    }

   /**
    * Places the children and reports the size actually taken.  The default
    * hands every child the whole rectangle, to match measureOverride.
    *
    * What comes of it may depend on finalSize and on what the children measured,
    * and never on where this element is: when only that has changed, nobody asks.
    */
    Size arrangeOverride(Size finalSize)
    {
        foreach (child; visualChildren)
            child.arrange(Rect(0, 0, finalSize.width, finalSize.height));

        return finalSize;
    }

   /**
    * Turns a property change into layout invalidation, as the property's
    * metadata asked for.
    *
    * This is what the affectsMeasure family is for, and what makes
    * `element.width = 200` mean something: the flags are declared once at
    * registration and every element honours them, whichever module registered
    * the property.
    *
    * Note that arrange() writes ActualWidth and ActualHeight and so arrives
    * here on every pass.  Neither carries a flag, and neither may.  A property
    * written by arranging that invalidated arranging would never settle, and
    * only the pass limit would catch it; affectsRender on either would be
    * quieter and no better -- it would re-arm the render queue from inside
    * the pass on every frame that changed a size, bypassing the check on the
    * rectangle actually having moved, and the coalescing would never get a
    * turn.
    */
    override void propertyChangedInternal(immutable(Property) property,
                                          ref immutable(PropertyMetadata) metadata,
                                          const(Value) oldValue,
                                          const(Value) newValue)
    {
        super.propertyChangedInternal(property, metadata, oldValue, newValue);

        if (property is themeProperty)
        {
            settlePalette();
            settleTheme();
        }
        else
        {
            if (_themeStyling !is null)
                _themeStyling.propertyChanged(property);

            if (property is paletteProperty)
                settlePalette();
        }

        lookInside(property, metadata, newValue);
        invalidateFor(metadata);
    }

    /// What is out of date once the value of a property is, or something in it.
    private void invalidateFor(ref immutable(PropertyMetadata) metadata)
    {
        // Measure subsumes arrange, so the cheaper request is only worth
        // making when the dearer one was not.
        if (metadata.affectsMeasure)
            invalidateMeasure();
        else if (metadata.affectsArrange)
            invalidateArrange();

        if (_visualParent !is null)
        {
            if (metadata.affectsParentMeasure)
                _visualParent.invalidateMeasure();
            else if (metadata.affectsParentArrange)
                _visualParent.invalidateArrange();
        }

        // Independent of the two above rather than another else-if.  Measure
        // subsumes arrange because working a size out again means placing it
        // again, but neither implies redrawing at the level of a flag, and a
        // property is entitled to claim both honestly.
        if (metadata.affectsRender)
            invalidateVisual();
    }

    /// Inherited values come from above, so a change to one goes to everything
    /// this element is above of.
    override void eachInheritanceChild(scope void delegate(CherryObject child) visit)
    {
        foreach (child; below)
            visit(child);
    }

   /**
    * Scrolls so that a region of this element's own space is seen, as far as there is
    * room for it, and says what part of this space it takes up then.
    *
    * It is asked of everything around an element that is to be brought into view, from
    * the inside out, before any of it is laid out again.  What does not scroll has
    * nothing to add to that.
    */
    Rect scrollTo(Rect region)
    {
        return region;
    }

   /**
    * Whether everything this element is made of is in place.  One that has still
    * to be built says no, and until it is what belongs to it counts as shown
    * although nobody shows it: it can have the keyboard, say, before the window
    * has been laid out for the first time.
    */
    @property bool isBuilt() const
    {
        return true;
    }

   /**
    * Called on the element right after it has been added to a parent.  By then
    * it has heard of every inherited value that came with the new place.
    */
    void onAttached(Element parent)
    {
    }

   /**
    * Called on the element right after it has been removed from a parent.
    */
    void onDetached(Element oldParent)
    {
    }

   /**
    * Takes a direct child out of whatever this element keeps it in, because the
    * child asked to leave: this is what detach() calls.
    *
    * A container overrides it with its own way of removing one, and that way is
    * expected to end in releaseChild and announceDetached like any other.
    */
    void detachChild(Element child)
    {
        throw new Exception(typeid(this).name
            ~ " has a child and does not override detachChild, so the child cannot leave it.");
    }

   /**
    * Checks that an element may become a child of this one.
    *
    * Throws: NullElementException when child is null, ElementParentException
    * when it already has a parent -- this element included -- or when it is this
    * element or an ancestor of it, which would close the tree into a cycle.  The
    * root of a tree has no parent either, so the first rule alone would let it
    * in under its own descendant.
    *
    * To be shown only it may well belong to somebody, but not be shown yet.
    */
    final void verifyAdoptable(const(Element) child, Link link = Link.both) const
    {
        if (child is null)
            throw new NullElementException("Null element cannot be added");
        if ((link & Link.logical) && child._parent !is null)
            throw new ElementParentException("The element already has a parent");
        if (child._visualParent !is null)
            throw new ElementParentException("The element is already shown by another one");

        verifyAcyclic(child);
    }

   /**
    * What gaining a child does to the tree, whatever the child is kept in.  A
    * container calls it when a child comes, and stores the child itself.
    *
    * Here rather than in onAttached: a subclass may override that hook and
    * has no obligation to chain, and one that forgot would break layout for
    * its whole subtree with nothing at the call site to show for it.  What a
    * tree does when it changes shape belongs to the tree.
    *
    * Telling the child is left to the caller, to be done last with
    * announceAttached: that runs somebody else's code, which may change the
    * tree again.
    *
    * Throws: what verifyAdoptable does, before anything has changed.
    */
    final void adoptChild(Element child, Link link = Link.both)
    {
        verifyAdoptable(child, link);

        if (link & Link.logical)
            child._parent = this;

        if (!(link & Link.visual))
            return;

        child._visualParent = this;

        if (child._leadsToLive)
            leadToLive();

        invalidateMeasure();
        child.invalidateMeasure();

        // It has never been drawn in this tree, whatever it did in the last
        // one.  Arranging will usually ask on its own, but only when the
        // placement changes -- a child re-added at the very rectangle it had
        // before would otherwise arrive invisible.
        child.invalidateVisual();
    }

   /**
    * What losing a child does to the tree.  A container calls it when a child
    * goes.
    *
    * This element's own measure is left to the caller, along with
    * announceDetached: several children can go at once, and one invalidation
    * covers them all.
    */
    final void releaseChild(Element child, Link link = Link.both)
    in {
        assert(child !is null);
        assert(!(link & Link.logical) || child._parent is this, "only a child can be released");
        assert(!(link & Link.visual) || child._visualParent is this, "only a child can be released");
    }
    do {
        if (link & Link.logical)
            child._parent = null;

        if (!(link & Link.visual))
            return;

        immutable vacated = child.leaveReach();

        child._visualParent = null;
        child.markLayoutDirty();

        // The hole a departing child leaves is the parent's to fill: the
        // child cannot ask for it, having just lost the tree the region was
        // expressed in.
        invalidateVisual(vacated);
        forgetReach();
    }

   /**
    * Tells a child that it has come, once the container has it in place.  The
    * last thing a container does about a new child.
    *
    * The child and everything in it hear which inherited values have changed
    * with the new place, get the styles meant for them there and hear whether
    * they are still enabled, and then the child's onAttached is called -- that
    * one only for a child that belongs to this element from now on.
    */
    final void announceAttached(Element child, Link link = Link.both)
    in {
        assert(child !is null);
    }
    do {
        // Whoever is only shown here may have been in its place already.
        auto former = link == Link.visual ? child._parent : null;

        if (former !is this)
        {
            child.placeChanged(former);
            child.enabledMayHaveChanged();

            // Outside of a window nobody has told it of another mode.
            if (s_hasInnerThemes)
                child.settlePalettes();
        }

        // A handler of one of those changes may have taken it out again, and
        // then it has been told that it is gone.
        if (child.above is this)
            root.attachedAsRoot(child);
        if ((link & Link.logical) && child._parent is this)
            child.onAttached(this);
    }

    /// The same for a child that has gone, and the last thing done about it.
    final void announceDetached(Element child, Link link = Link.both)
    in {
        assert(child !is null);
    }
    do {
        if (child.above !is this)
        {
            child.placeChanged(this);
            child.enabledMayHaveChanged();
        }

        root.detachedAsRoot(child);

        if (link & Link.logical)
            child.onDetached(this);
    }

   /**
    * Puts another child, or null for none, in the place of the only one: the
    * whole of what a container of one does about its children.  The same child
    * again is no change.
    *
    * The same child in another way is one: it stops being shown here, or starts
    * to be, and stays where it is.
    *
    * Throws: what verifyAdoptable does, except that null is fine.  The child
    * that was there then stays.
    */
    final void replaceChild(ref OnlyChild place, Element value, Link link = Link.both)
    {
        auto old = place.element;
        immutable formerLink = place._link;

        if (value is old && (value is null || link == formerLink))
            return;

        // What each of the two has to do with this element from now on, or no
        // longer.
        immutable coming = cast(Link) (value is old ? link & ~formerLink : link);
        immutable going = cast(Link) (value is old ? formerLink & ~link : formerLink);

        // The one step that can refuse, and so the first.
        if (value !is null && coming)
            adoptChild(value, coming);

        place = OnlyChild(value, link);

        if (old !is null && going)
        {
            releaseChild(old, going);
            invalidateMeasure();
        }

        // Telling them goes last, because it runs somebody else's code, and that
        // may well change the child again -- in which case the element that was
        // on its way in is already out, and has nothing to be told.
        if (old !is null && going)
            announceDetached(old, going);
        if (value !is null && coming && value is place.element)
            announceAttached(value, coming);
    }

package(cherry.ui):
   /*
    * The elements this one is above of: those it shows, and those in it that
    * nobody shows.  What goes down through the tree goes to these.
    */
    final @property ChildrenView below()
    {
        auto shown = visualChildren;
        Element[] rest;

        foreach (child; logicalChildren)
            if (child._visualParent is null)
                rest ~= child;

        if (rest.length == 0)
            return shown;

        foreach_reverse (i; 0 .. shown.length)
            rest = shown[i] ~ rest;

        return ChildrenView(rest);
    }

   /*
    * Puts out of date what goes by something that has changed inside of a value: the
    * colour of the brush that an element is painted with.  For this element and all it
    * shows; the layout pass calls it on every surface.
    *
    * An element does not hear of such a change.  The brush would have to know the element
    * for that and would keep it in memory, long after it has left the window.  So the
    * brush only says that it has changed, and here everybody looks after his own.
    *
    * Only what leads to something that can change is gone through, and nothing else in
    * the tree.  Returns whether this element still does.
    */
    final bool catchUp()
    {
        import std.algorithm.searching : any;

        if (!_leadsToLive)
            return false;

        // Taken back first and not at the end: what is called here may bring something
        // that can change to a place that has been gone through already.
        _leadsToLive = false;
        scope (failure) _leadsToLive = true;

        foreach (ref entry; _live)
        {
            if (entry.value is null)
                continue;

            immutable last = entry.value.lastChange;
            immutable isNew = last > entry.seen;
            entry.seen = last;

            // For the last time.
            if (entry.value.isFrozen)
                entry.value = null;
            if (isNew)
                invalidateFor(*metadataFor(entry.property, this));
        }

        bool isLive = _live.any!(entry => entry.value !is null);

        if (!isLive)
            _live = null;

        foreach (child; visualChildren)
            if (child.catchUp())
                isLive = true;

        if (isLive)
            _leadsToLive = true;

        return _leadsToLive;
    }

    /// Whether someone shows the element, or it is a root and needs nobody to.
    final @property bool isShown() const
    {
        return _visualParent !is null || (_parent is null && templateOwner is null);
    }

   /*
    * Whether the element has its place on the screen as far as anybody can tell,
    * leaving aside what may hide it: it is shown, or will be once the one it is
    * in has been built.
    */
    final @property bool isPlaced() const
    {
        return isShown || (_parent !is null && !_parent.isBuilt);
    }

   /*
    * Has everything around this element scroll to it, or to a region of it.  The layout
    * pass calls this once all of it has a place, and what is hidden has none.
    */
    final void reveal(Rect region, bool hasRegion)
    {
        for (auto e = this; e !is null; e = e._visualParent)
            if (!e.visible)
                return;

        if (!hasRegion)
        {
            // And what it draws around itself, such as the frame that says it has the
            // keyboard.
            immutable drawn = currentReach();

            region = Rect(0, 0, actualWidth, actualHeight)
                .unite(Rect(drawn.x - arrangedRect.x, drawn.y - arrangedRect.y, drawn.width, drawn.height));
        }

        for (auto e = this; e._visualParent !is null; e = e._visualParent)
        {
            region.x += e.arrangedRect.x;
            region.y += e.arrangedRect.y;
            region = e._visualParent.scrollTo(region);
        }
    }

package(cherry.ui):
   /*
    * Has every theme that was given to this element or to one below look again which
    * of its palettes it is to use.  For the window, which hears when that changes.
    */
    final void settlePalettes()
    {
        settlePalette();

        eachInheritanceChild((CherryObject child) {
            if (auto element = cast(Element) child)
                element.settlePalettes();
        });
    }

private:
   /*
    * A theme that was given to this very element brings its palette with it, which
    * is weaker than one the element was given as well.
    */
    void settlePalette()
    {
        immutable origin = valueOrigin(themeProperty);
        auto own = origin == ValueOrigin.default_ || origin == ValueOrigin.inherited ? null : theme;
        auto brought = own is null ? null : own.palette;

        if (brought is null)
        {
            clearValue(paletteProperty, ValueOrigin.theme);
            return;
        }

        // Only a window has it on behalf of the theme, and that one is told.
        if (origin != ValueOrigin.theme)
            s_hasInnerThemes = true;

        setValue(paletteProperty, ValueOrigin.theme, Value(brought));
    }

    /// Puts the style to work that the theme has for this element.
    void settleTheme()
    {
        // As with the styles from above, the parts of a template follow the control
        // they are in, unless they are controls themselves.
        auto from = templateOwner is null || isOpenToStyles ? theme : null;
        auto wanted = from is null ? null : from.styles.find(typeid(this));

        if (_themeStyling is null)
        {
            if (wanted is null)
                return;

            _themeStyling = new Styling(this, ValueOrigin.theme);
        }

        if (_themeStyling.style !is wanted)
            _themeStyling.change(wanted);
    }

    /// From now on the theme is seen here, and has to stay as it is.
    static Value usedTheme(Object, Value value)
    {
        if (value.empty)
            return Value(cast(Theme) null);

        if (auto theme = value.get!Theme)
            theme.use();

        return value;
    }

    /// From now on the palette is seen here, and has to stay as it is.
    static Value usedPalette(Object, Value value)
    {
        if (auto palette = paletteIn(value))
            palette.freeze();

        return value;
    }

    static Value completePalette(const(Value) value, const(Value) under)
    {
        auto palette = paletteIn(value);
        auto below = paletteIn(under);

        if (palette is null)
            palette = below;

        return palette is null ? Value.init : Value(palette.over(below));
    }

    static Palette paletteIn(const(Value) value)
    {
        return value.empty ? null : value.get!Palette;
    }

    static void enabledChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto element = cast(Element) cast() obj)
            element.enabledMayHaveChanged();
    }

    static void reachChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto element = cast(Element) cast() obj)
            element.root.settleInputAsRoot(element);
    }

    static void opacityChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        // Nothing at all is the only amount that matters here: a fade goes
        // through a hundred others on the way.
        if ((oldValue.get!float > 0) == (newValue.get!float > 0))
            return;

        if (auto element = cast(Element) cast() obj)
            element.root.settleInputAsRoot(element);
    }

   /*
    * To be called when `enabled` has changed or the element has got another
    * place in the tree.
    *
    * The input is settled once and at the end, when the whole subtree already
    * knows: whoever is told that it lost the keyboard finds everything around
    * it in its final state.
    */
    void enabledMayHaveChanged()
    {
        if (settleEnabled())
            root.settleInputAsRoot(this);
    }

   /*
    * Works out isEnabled for this element and, if that changed it, for
    * everything below.  Returns whether it did.
    *
    * It goes by what is there now and not by what has just changed, so calling
    * it once too often does nothing, and a handler that switches something back
    * on the way leaves no stale answer behind.
    *
    * The element above is the inheritanceParent: being disabled comes down the
    * way an inherited value does.  It is not one, because a value of its own
    * would shield an element from it, and `enabled: true` inside a disabled
    * panel must not.
    */
    bool settleEnabled()
    {
        auto above = cast(const(Element)) inheritanceParent;
        immutable now = enabled && (above is null || above.isEnabled);

        if (now == _isEnabled)
            return false;

        _isEnabled = now;
        setValue(isEnabledKey, Value(now));

        eachInheritanceChild((CherryObject child) {
            if (auto element = cast(Element) child)
                element.settleEnabled();
        });

        return true;
    }

    /// The half of verifyAdoptable that holds whoever the parent is now.
    void verifyAcyclic(const(Element) child) const
    {
        if (child is this || child.isAncestorOf(this))
            throw new ElementParentException("Adding this element would create a cycle in the tree");
    }

   /*
    * The one width range and the one height range an element may end up in,
    * from Width, Height and the four bounds together.
    *
    * They are not rivals.  A width of its own collapses the range onto itself;
    * an unset one leaves it floored at the minimum and open up to the maximum.
    * That collapse is what keeps the old behaviour intact: with a Width set,
    * minWidth and maxWidth are both that width, so clamping against the range
    * replaces the offered constraint exactly as the plain assignment used to.
    *
    * The two lines per axis apply the maximum to the width first and the
    * minimum last, which is what makes a MinWidth of 300 beat a MaxWidth of
    * 100 instead of leaving a range nothing can satisfy.
    */
   /*
    * How far into the room the element starts.
    *
    * Stretch degenerates rather than being a fourth case.  An element bigger
    * than the room cannot be stretched into it, and starting it at the near
    * edge means what gets cut off is the far side rather than both; one that
    * is smaller and still could not stretch -- because a width of its own or a
    * maximum stopped it -- ends up centred, which is what the arithmetic below
    * already says.
    *
    * Two functions rather than one because the two enums name their members
    * differently, and matching them by ordinal instead is the kind of coupling
    * that breaks in silence.  final switch makes a new member a compile error
    * here rather than a wrong answer at run time.
    */
    static float horizontalOffset(HorizontalAlignment alignment, float room, float taken)
    {
        final switch (alignment)
        {
            case HorizontalAlignment.left:    return 0;
            case HorizontalAlignment.center:  return (room - taken) * 0.5f;
            case HorizontalAlignment.right:   return room - taken;
            case HorizontalAlignment.stretch: return taken > room ? 0 : (room - taken) * 0.5f;
        }
    }

    /// ditto
    static float verticalOffset(VerticalAlignment alignment, float room, float taken)
    {
        final switch (alignment)
        {
            case VerticalAlignment.top:     return 0;
            case VerticalAlignment.center:  return (room - taken) * 0.5f;
            case VerticalAlignment.bottom:  return room - taken;
            case VerticalAlignment.stretch: return taken > room ? 0 : (room - taken) * 0.5f;
        }
    }

    static struct MinMax
    {
        this(Element e)
        {
            maxWidth = e.maxWidth;
            minWidth = e.minWidth;
            maxWidth = atLeast(atMost(e.isWidthSet ? e.width : float.infinity, maxWidth), minWidth);
            minWidth = atLeast(atMost(e.isWidthSet ? e.width : 0.0f,           maxWidth), minWidth);

            maxHeight = e.maxHeight;
            minHeight = e.minHeight;
            maxHeight = atLeast(atMost(e.isHeightSet ? e.height : float.infinity, maxHeight), minHeight);
            minHeight = atLeast(atMost(e.isHeightSet ? e.height : 0.0f,           maxHeight), minHeight);
        }

        float minWidth;
        float maxWidth;
        float minHeight;
        float maxHeight;
    }

   /*
    * The layout pass this element belongs to, which is the one belonging to
    * the dispatcher it is bound to.
    */
    LayoutManager layoutManager()
    {
        return LayoutManager.forCurrentThread();
    }

    /// What a property has for a value, as long as that is not frozen, or null.  And up to
    /// when its changes have been seen to.
    static struct LiveValue
    {
        immutable(Property) property;
        Freezable           value;
        ulong               seen;
    }

    /// Notes down the new value of a property if it can change from the inside, and if
    /// that matters to the picture.
    void lookInside(immutable(Property) property, ref immutable(PropertyMetadata) metadata,
                    const(Value) value)
    {
        if (!metadata.affectsRender && !metadata.affectsMeasure && !metadata.affectsArrange)
            return;

        auto live = liveIn(value);
        bool isKnown;

        foreach (ref entry; _live)
        {
            if (entry.property is property)
            {
                entry.value = live;
                entry.seen = Freezable.now;
                isKnown = true;
            }
        }

        if (live is null)
            return;
        if (!isKnown)
            _live ~= LiveValue(property, live, Freezable.now);

        live.watch();
        leadToLive();
    }

    /// ditto
    void leadToLive() pure nothrow @nogc
    {
        for (auto e = this; e !is null && !e._leadsToLive; e = e._visualParent)
            e._leadsToLive = true;
    }

   /*
    * Marks an element that has just left the tree.
    *
    * The flags alone, with no queue entry: an element with no parent has no
    * rectangle to be placed in and nothing to be measured against, so a pass
    * has nowhere to put it.  Being marked is what makes it lay itself out
    * properly when it joins a tree again -- and joining one invalidates the
    * new parent, which is what brings the pass down to it.
    */
    void markLayoutDirty() pure nothrow @nogc
    {
        _measureDirty = true;
        _arrangeDirty = true;

        // The visual mark is deliberately not set here.  An element that has
        // just left the tree is in no surface, so there is nothing to repaint
        // -- and unlike layout there is no way back: rejoining a tree
        // invalidates the new parent's measure, which brings a pass down to
        // the child, but nothing corresponding would ever clear a visual mark
        // left here.  It would stick for the life of the element.
    }

   /*
    * Invokes the handlers this element runs for the args' event, respecting
    * the handled flag.  Iterates a snapshot of the handler list, so
    * handlers may add or remove handlers while the event is delivered.
    *
    * The class tier goes first, whatever this element's own list holds: what a
    * control is made of does not queue up behind what somebody asked to hear
    * about.  The early return below is under it for that reason -- an element
    * nobody subscribed to still has a type, and the type may have plenty to say.
    */
    void invokeLocalHandlers(RoutedEventArgs args)
    {
        invokeClassHandlers(this, args);

        auto list = args.routedEvent.id in _handlers;
        if (list is null)
            return;

        foreach (entry; *list)
        {
            if (!args.handled || entry.handledEventsToo)
                entry.handler(this, args);
        }
    }

    struct HandlerEntry
    {
        RoutedEventHandler handler;
        bool handledEventsToo;
    }

    // Written only by the shared static constructor above.  Private because
    // the key is the write permission for the actual size: publishing it would
    // let anyone claim an element is a size it was never arranged at.
    static immutable(ReadOnlyPropertyKey) actualWidthKey;
    static immutable(ReadOnlyPropertyKey) actualHeightKey;
    static immutable(ReadOnlyPropertyKey) isMouseOverKey;
    static immutable(ReadOnlyPropertyKey) isFocusedKey;
    static immutable(ReadOnlyPropertyKey) isEnabledKey;
    static immutable(ReadOnlyPropertyKey) isDefaultedKey;
    static immutable(ReadOnlyPropertyKey) isFocusVisibleKey;

    // Where it is and who shows it: see the top of the class.
    // Whether any element of this thread but a window has been given a theme.
    static bool          s_hasInnerThemes;

    // The style of the theme at work here, and null until there has been one.
    Styling              _themeStyling;

    // The values that can change without the property hearing of it, and null while there
    // are none.  See catchUp.
    LiveValue[]          _live;
    // Whether there are any, here or in something that is shown here.  What shows an
    // element of which this is true says so too.
    bool                 _leadsToLive;

    Element              _parent;
    Element              _visualParent;
    HandlerEntry[][uint] _handlers;
    // What the parent is told this element costs: the content's size, bounded,
    // plus the margin, and never more than the parent offered.
    Size                 _desiredSize;
    // What the content actually needed, before the offer above was allowed to
    // cut it down, and with the margin excluded so it lines up directly with
    // the slot-less-margin arrange works in.  arrange goes back to this
    // whenever the element is not being stretched: the clipped size is what
    // the parent could spare, which is not the same as what was wanted.
    Size                 _unclippedDesiredSize;
    // The availableSize the last measure that ran was given, as it arrived --
    // before Width and Height are laid over it, since that is what the next
    // caller's availableSize gets compared against.
    Size                 _previousConstraint;
    // The rectangle the parent handed down, which is not where the element
    // ends up once a margin and an alignment have had their say.  This is what
    // the early-out compares against and what arrangeAsRoot passes again:
    // going back to the placement instead would let a right-aligned element
    // walk across its slot, one pass at a time.
    Rect                 _arrangeSlot;
    // The room the parent granted, in this element's own space, and whether the
    // element outgrew it.  Two fields rather than an empty rectangle standing
    // for "none", because a parent that granted nothing at all is a real answer
    // and Rect.init is how it arrives.
    Rect                 _layoutClip;
    bool                 _layoutClipped;
    bool                 _measureDirty = true;
    bool                 _arrangeDirty = true;
    bool                 _mouseCaptured;
    // What the property says, kept beside it: this is asked about every element
    // that joins a tree and by every walk that looks for one to take the input.
    // Written by settleEnabled only, together with the property.
    bool                 _isEnabled = true;
}

/*
 * The two clamps layout spends its time in, named for what they mean rather
 * than for which way round the comparison goes.
 *
 * Written as comparisons rather than through std.algorithm so that an infinite
 * ceiling costs one test and nothing else: `value > infinity` is false, so a
 * maximum nobody set drops straight out.
 */
private float atLeast(float value, float floor) pure nothrow @nogc
{
    return value < floor ? floor : value;
}

/// ditto
private float atMost(float value, float ceiling) pure nothrow @nogc
{
    return value > ceiling ? ceiling : value;
}

/*
 * A length a margin may have driven below zero.
 *
 * Spelled `> 0` rather than as atLeast(value, 0) on purpose: this sits at the
 * outer edge of the arithmetic, and a NaN arriving from somewhere comes out of
 * here as zero instead of travelling on into a constraint, where it would
 * defeat the measure early-out for good.
 */
private float notBelowZero(float value) pure nothrow @nogc
{
    return value > 0 ? value : 0;
}

/**
 * Carries the size an element had and the size it has now.
 *
 * Both are given because a handler almost always wants the difference: a
 * renderer that scales, a scroll viewer that re-clamps its offset, a log that
 * says what changed.  Recomputing it from the element alone is impossible --
 * by the time the handler runs, the old size is gone.
 */
class SizeChangedEventArgs : RoutedEventArgs
{
    this(immutable(RoutedEvent) routedEvent, Size previousSize, Size newSize)
    {
        super(routedEvent);

        _previousSize = previousSize;
        _newSize = newSize;
    }

   /**
    * The size the element was arranged at before this pass.
    */
    @property Size previousSize() const pure nothrow @nogc
    {
        return _previousSize;
    }

   /**
    * The size it has been arranged at now.
    */
    @property Size newSize() const pure nothrow @nogc
    {
        return _newSize;
    }

   /**
    * Whether that dimension is the one that changed.  An element that only
    * grew taller raises the event with widthChanged false.
    */
    @property bool widthChanged() const pure nothrow @nogc
    {
        return _previousSize.width != _newSize.width;
    }

    /// ditto
    @property bool heightChanged() const pure nothrow @nogc
    {
        return _previousSize.height != _newSize.height;
    }

private:
    Size _previousSize;
    Size _newSize;
}

/// Thrown when a referenced $(D Element) is not found in an $(D Elements) collection.
class ElementNotFoundException : Exception
{
    this(string msg, string file = __FILE__, size_t line = __LINE__) pure nothrow @safe
    {
        super(msg, file, line);
    }
}

/// Thrown when a $(D null) element is added to a container that takes elements.
class NullElementException : Exception
{
    this(string msg, string file = __FILE__, size_t line = __LINE__) pure nothrow @safe
    {
        super(msg, file, line);
    }
}

/**
* Thrown when adding an element would break the "one element, one parent"
* rule: the element already has a parent, it occurs more than once in the
* array being assigned, or it would be stored at several positions at once.
* Also thrown when the element is the container it is being added to or one of
* that container's ancestors, which would close the tree into a cycle.
*/
class ElementParentException : Exception
{
    this(string msg, string file = __FILE__, size_t line = __LINE__) pure nothrow @safe
    {
        super(msg, file, line);
    }
}

/**
* A collection of the child elements of an owner element.
*
* An element cannot be in two places at the same time, so the collection
* enforces the "one element, one parent" rule with the $(D parent) property of
* the element:
* $(UL
*   $(LI Only an element without a parent can be added. Adding sets its
*        parent to the owner $(I before) $(D onChanged) is raised, so handlers
*        already see a consistent state.)
*   $(LI Every change invalidates the layout and the picture of the owner. The
*        owner has nothing to subscribe to and nothing to forget.)
*   $(LI $(D onAttached) and $(D onDetached) of the elements are called last,
*        when the notification is over, so these two may change the collection
*        again while an $(D onChanged) handler may not. They are called even
*        if a handler throws: the change stands, and the element has to know
*        about it.)
*   $(LI The owner and its ancestors cannot be added. The root of a tree has
*        no parent either, so the rule above would let it in under its own
*        descendant.)
*   $(LI Removing resets the parent to $(D null) only when the
*        $(D OperationKind.beforeRemove) handlers have run. If a handler throws,
*        the removal is cancelled and the parents stay untouched. By the time
*        $(D OperationKind.removed) is raised the elements are out of the
*        collection and have no parent.)
*   $(LI Replacing an item with $(D set) resets the parent of the replaced
*        element. Replacing an element with itself is rejected like adding any
*        other element that already has a parent.)
*   $(LI $(D c = [a, b, c]) replaces the whole content. The array is checked
*        as a whole before anything is removed, so elements that are in the
*        collection now may appear in it again, while duplicates and elements
*        of other parents are rejected without changing the collection.)
*   $(LI A range of several positions cannot be assigned with one element
*        ($(D c[1 .. 3] = e)): the same element cannot occupy several
*        positions.)
* )
*
* The class relies on the invariant that an element's parent is the owner
* $(I if and only if) the element is in this collection. Therefore an owner
* must have at most one $(D Elements) collection, and the $(D parent) setter of
* $(D Element) must not modify the collection it is called from.
*/
class Elements : Collection!Element
{
    /// Returned by search methods when nothing is found.
    enum size_t notFound = size_t.max;

    /**
    * Creates an empty collection.
    *
    * Params:
    *   owner = The element that becomes the parent of every element added to
    *           this collection. Must not be $(D null): an element with a
    *           $(D null) parent would look as if it was not in any collection.
    */
    this(Element owner)
    in {
        assert(owner !is null, "The owner of an Elements collection must not be null");
    }
    do {
        _owner = owner;
    }

    // Declaring opIndexAssign here hides the overloads of the base class, so
    // both of them are overridden explicitly.

    /**
    * Replaces the element at the specified index.
    *
    * Params:
    *   e = The new element; it must not have a parent.
    *   i = The index of the element to replace. Must be less than $(D length).
    *
    * Returns:
    *   The element that was set.
    */
    override Element opIndexAssign(Element e, size_t i)
    {
        return super.opIndexAssign(e, i);
    }

    /**
    * Assigns an element to a range of positions - which is only allowed for a
    * range of at most one position, because the same element cannot be in
    * several places at once.
    *
    * Params:
    *   e = The element to assign.
    *   s = The range $(D [s[0] .. s[1])), as given by $(D c[a .. b]).
    *
    * Throws:
    *   $(D ElementParentException) if the range has more than one position.
    */
    override void opIndexAssign(Element e, size_t[2] s)
    in {
        assert(s[0] <= s[1] && s[1] <= length, "Slice is out of range");
    }
    do {
        immutable n = s[1] - s[0];

        if (n > 1)
            throw new ElementParentException("A single element cannot occupy several positions");

        // A single position goes through set(), which also resets the parent
        // of the element that is being replaced.
        if (n == 1)
            opIndexAssign(e, s[0]);
    }

    // Declaring remove(Element) hides remove(size_t) of the base class.
    alias remove = CollectionBase.remove;

    /**
    * Returns the index of the specified element.
    *
    * An element whose parent is not the owner cannot be in this collection,
    * so such elements are rejected without searching.
    *
    * Params:
    *   element = The element to find.
    *
    * Returns:
    *   The index of the element, or $(D notFound) if the collection does not
    *   contain it.
    */
    size_t indexOf(Element element) const
    {
        if (element is null || element.parent !is _owner)
            return notFound;

        foreach (i; 0 .. length)
            if (_container[i].get!Element is element)
                return i;

        return notFound;
    }

    /**
    * Returns the element at the specified index.
    *
    * Params:
    *   index = The index of the element. Must be less than $(D length).
    *
    * Returns:
    *   The element at the specified index.
    */
    Element elementAt(size_t index) const
    {
        return item(index).get!Element;
    }

    /**
    * The elements as they stand now, in a view that later changes do not
    * touch.
    *
    * This is what to walk when the walk runs code that may change the
    * collection; the ranges of $(D c[]) and $(D c[a .. b]) are invalidated by
    * any change. The array under the view is kept until the next change, so
    * walking a collection that stays the same allocates nothing.
    */
    @property ChildrenView snapshot()
    {
        if (_snapshot.length != length)
        {
            // A new array every time: the old one may still be walked.
            auto elements = new Element[](length);

            foreach (i, ref element; elements)
                element = elementAt(i);

            _snapshot = elements;
        }

        return ChildrenView(_snapshot);
    }

    /**
    * Returns true if the specified element is in this collection.
    *
    * Params:
    *   element = The element to look for.
    */
    bool contains(Element element) const
    {
        return indexOf(element) != notFound;
    }

    /**
    * Inserts an element before the reference element.
    *
    * Params:
    *   newElement       = The element to insert; it must not have a parent.
    *   referenceElement = An element of this collection.
    *
    * Throws:
    *   $(D ElementNotFoundException) if $(D referenceElement) is not in this
    *   collection, $(D NullElementException) or $(D ElementParentException)
    *   if $(D newElement) cannot be added.
    */
    void insertBefore(Element newElement, Element referenceElement)
    {
        insert(newElement, requireIndexOf(referenceElement));
    }

    /**
    * Inserts an element after the reference element.
    *
    * Params:
    *   newElement       = The element to insert; it must not have a parent.
    *   referenceElement = An element of this collection.
    *
    * Throws:
    *   $(D ElementNotFoundException) if $(D referenceElement) is not in this
    *   collection, $(D NullElementException) or $(D ElementParentException)
    *   if $(D newElement) cannot be added.
    */
    void insertAfter(Element newElement, Element referenceElement)
    {
        insert(newElement, requireIndexOf(referenceElement) + 1);
    }

    /**
    * Removes the specified element from this collection.
    *
    * Params:
    *   element = The element to remove.
    *
    * Throws:
    *   $(D ElementNotFoundException) if the element is not in this collection.
    */
    void remove(Element element)
    {
        remove(requireIndexOf(element));
    }

protected:
    /**
    * Returns the index of the specified element.
    *
    * Throws:
    *   $(D ElementNotFoundException) if the element is not in this collection.
    */
    size_t requireIndexOf(Element element) const
    {
        immutable i = indexOf(element);

        if (i == notFound)
            throw new ElementNotFoundException("The Element is not in this collection");

        return i;
    }

    /**
    * Checks a single element that is about to be added.
    *
    * Throws:
    *   $(D ValueTypeException) if the value is not an $(D Element),
    *   $(D NullElementException) if it is $(D null) and
    *   $(D ElementParentException) if the element already has a parent or is
    *   the owner or one of its ancestors.
    */
    override void validateValue(Value v)
    {
        super.validateValue(v);

        _owner.verifyAdoptable(v.get!Element);
    }

    /**
    * Checks a whole array that is about to replace the content of the
    * collection, before anything is removed.
    *
    * Unlike $(D validateValue) it accepts elements that are in the collection
    * right now (their parent is the owner): they are detached when the old
    * content is cleared and added again afterwards. Elements of other parents,
    * the owner and its ancestors, $(D null) elements and elements that occur
    * more than once are rejected.
    * Duplicates are found in linear time by remembering the identity of every
    * element seen so far.
    *
    * Throws:
    *   $(D ValueTypeException), $(D NullElementException) or
    *   $(D ElementParentException); the collection is left unchanged.
    */
    override void validateItems(Value[] items)
    {
        // identity of the objects, not opEquals / toHash of Element
        bool[void*] seen;

        foreach (v; items)
        {
            super.validateValue(v);

            auto e = v.get!Element;

            if (e is null)
                throw new NullElementException("Null element cannot be added");
            if (e.above !is null && e.above !is _owner)
                throw new ElementParentException("The element already has a parent");

            _owner.verifyAcyclic(e);

            void* key = cast(void*) e;

            if (key in seen)
                throw new ElementParentException("The same element occurs more than once");

            seen[key] = true;
        }
    }

    /**
    * Brings the tree in step with the collection, raises $(D onChanged) and
    * then tells the elements what happened to them.
    */
    override void notify(OperationKind kind, size_t index, size_t newIndex,
                         size_t count, Value oldValue = Value.init,
                         Value[] removedItems = null)
    {
        _snapshot = null;

        final switch (kind)
        {
            case OperationKind.append:
            case OperationKind.insert:
            {
                auto added = elementAt(index);

                _owner.adoptChild(added);

                scope (exit) _owner.announceAttached(added);

                super.notify(kind, index, newIndex, count, oldValue);
                break;
            }

            case OperationKind.set:
            {
                // only single items can be replaced, see opIndexAssign
                auto replaced = oldValue.get!Element;
                auto added = elementAt(index);

                _owner.releaseChild(replaced);
                _owner.adoptChild(added);

                scope (exit)
                {
                    _owner.announceDetached(replaced);
                    _owner.announceAttached(added);
                }

                super.notify(kind, index, newIndex, count, oldValue);
                break;
            }

            case OperationKind.move:
                _owner.invalidateMeasure();

                // The order is also who is drawn over whom, and two elements
                // that overlap can trade places without either rectangle
                // changing -- which is all arranging would have noticed.
                elementAt(newIndex).invalidateVisual();

                super.notify(kind, index, newIndex, count, oldValue);
                break;

            case OperationKind.beforeRemove:
                // Nothing yet: a handler can still cancel the removal by
                // throwing.
                super.notify(kind, index, newIndex, count, oldValue);
                break;

            case OperationKind.removed:
            {
                foreach (item; removedItems)
                    _owner.releaseChild(item.get!Element);

                _owner.invalidateMeasure();

                scope (exit)
                {
                    foreach (item; removedItems)
                        _owner.announceDetached(item.get!Element);
                }

                super.notify(kind, index, newIndex, count, oldValue, removedItems);
                break;
            }
        }
    }

private:
    Element _owner;

    // What snapshot() handed out last, or null since the last change.
    Element[] _snapshot;
}

version (unittest)
{
   /*
    * An element that keeps children, for the tests of everything below the
    * controls: the tree, the layout pass, the events, the window.
    *
    * They need a container, and none of these modules may import a control to
    * get one -- the banner in controls/stackpanel.d says why, and a test import
    * is still an import.  A Panel in all but name: it stores the children and
    * lays them out the way Element does on its own, each one in the whole of
    * the room.
    */
    package(cherry.ui) class TestContainer : Element
    {
        this()
        {
            _children = new Elements(this);
        }

        final @property inout(Elements) children() inout pure nothrow @safe @nogc
        {
            return _children;
        }

        override @property ChildrenView logicalChildren()
        {
            return _children.snapshot;
        }

        override @property size_t childCount() const pure nothrow @nogc
        {
            return _children.length;
        }

        protected override void detachChild(Element child)
        {
            _children.remove(child);
        }

        private Elements _children;
    }
}

version (unittest)
{
   /*
    * What a template makes of a control: something in it that is not shown by
    * itself but by a part somewhere inside -- frame, column and place.
    */
    package(cherry.ui) class TestFrame : Element
    {
        this()
        {
            column = new TestPart(this);
            place = new TestPart(this);
            column.children.add(place);
        }

        /// Shows the parts, and the filling in its place.
        void build()
        {
            _built = true;
            replaceChild(_top, column, Link.visual);
            place.show(filling);
        }

        final @property inout(Element) filling() inout { return _filling.element; }

        final @property void filling(Element value)
        {
            place.show(null);
            replaceChild(_filling, value, Link.logical);

            if (_built)
                place.show(value);
        }

        TestPart column;
        TestPart place;

        override @property ChildrenView logicalChildren() { return _filling.view; }
        override @property size_t childCount() const pure nothrow @nogc { return _filling.count; }
        override @property ChildrenView visualChildren() { return _top.view; }

        protected override void detachChild(Element child) { filling = null; }
        protected override @property bool isBuilt() const { return _built; }

        private OnlyChild _filling;
        private OnlyChild _top;
        private bool      _built;
    }

    /// ditto
    package(cherry.ui) final class TestPart : TestContainer
    {
        this(Element owner)
        {
            madeFor(owner);
        }

        /// Shows something that belongs to somebody else.
        void show(Element element)
        {
            replaceChild(_shown, element, Link.visual);
        }

        override @property ChildrenView visualChildren()
        {
            return _shown.count ? _shown.view : super.visualChildren;
        }

        private OnlyChild _shown;
    }
}

unittest
{
    // In one element and shown by another: what each of the links says before
    // the frame has been built, and after.
    import std.algorithm.comparison : equal;
    import std.exception : assertThrown;

    auto root = new TestContainer;
    auto frame = new TestFrame;
    auto filling = new TestContainer;
    auto leaf = new Element;

    filling.children.add(leaf);
    root.children.add(frame);
    frame.filling = filling;

    assert(filling.parent is frame && filling.visualParent is null && filling.above is frame);
    assert(filling.isPlaced, "it will be shown as soon as there is something to show it");
    assert(leaf.root is root && frame.below.equal!"a is b"([filling]));

    frame.build();
    assert(filling.parent is frame && filling.visualParent is frame.place);
    assert(filling.above is frame.place && filling.isPlaced);
    assert(frame.column.parent is null && frame.column.visualParent is frame);
    assert(frame.childCount == 1 && frame.logicalChildren[0] is filling);
    assert(frame.visualChildCount == 1 && frame.visualChild(0) is frame.column);
    assert(frame.below.equal!"a is b"([frame.column]));

    assert(leaf.ancestors.equal!"a is b"([filling, frame.place, frame.column, frame, root]));
    assert(root.descendants.equal!"a is b"([frame, frame.column, frame.place, filling, leaf]));
    assert(leaf.root is root && frame.isAncestorOf(leaf) && frame.column.isAncestorOf(leaf));

    // It is taken, and so are the parts; and nothing goes round in circles.
    auto other = new TestContainer;
    assertThrown!ElementParentException(other.children.add(filling));
    assertThrown!ElementParentException(other.children.add(frame.column));
    assertThrown!ElementParentException(new TestPart(other).show(filling));
    assertThrown!ElementParentException(filling.children.add(root));
    assertThrown!ElementParentException(filling.children.add(frame.column));

    // It leaves the one it is in, and with that the one that shows it.
    frame.column.detach();
    assert(frame.column.visualParent is frame, "not a child of anybody");
    filling.detach();
    assert(filling.parent is null && filling.visualParent is null && filling.above is null);
    assert(frame.filling is null && frame.childCount == 0);
    other.children.add(filling);

    // In a frame that shows no filling it is nowhere to be seen.
    frame.place.show(new Element);
    auto lost = new Element;
    frame.replaceChild(frame._filling, lost, Link.logical);
    assert(!lost.isPlaced && lost.above is frame);
    assert(frame.below.equal!"a is b"([frame.column, lost]));
}

unittest
{
    // What comes down goes by who shows an element: the parts can change it on
    // the way to what is in the frame.
    static class Note : TestContainer
    {
        shared static this()
        {
            PropertyMetadata meta;
            meta.defaultValue = Value(0);
            meta.inherits = true;
            inkProperty = Property.registerAttached("testInk", getRtti!int(), getRtti!Element(), meta);
        }

        static immutable(Property) inkProperty;

        string[] log;

        protected override void onAttached(Element parent) { log ~= "in"; }
        protected override void onDetached(Element parent) { log ~= "out"; }
    }

    int ink(Element element) { return element.getValue(Note.inkProperty).get!int; }

    auto frame = new TestFrame;
    auto note = new Note;
    auto heard = 0;
    note.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                               const(Value) oldValue, const(Value) newValue) {
        if (property is Note.inkProperty)
            ++heard;
    };

    frame.setValue(Note.inkProperty, Value(1));
    frame.column.setValue(Note.inkProperty, Value(2));

    frame.filling = note;
    assert(ink(note) == 1 && heard == 1 && note.log == ["in"]);
    frame.build();
    assert(ink(note) == 2 && heard == 2 && note.log == ["in"], "it has not gone anywhere");

    frame.column.enabled = false;
    assert(!note.isEnabled);
    frame.column.enabled = true;
    assert(note.isEnabled);

    frame.filling = null;
    assert(ink(note) == 0 && note.log == ["in", "out"]);

    // A new one, now that the frame is built.
    auto second = new Note;
    frame.filling = second;
    assert(ink(second) == 2 && second.log == ["in"]);
}

unittest
{
    // Layout goes by who shows an element as well, and one that nobody shows is
    // left alone until somebody does.
    auto frame = new TestFrame;
    auto filling = new Element;
    filling.width = 40;
    filling.height = 20;
    frame.filling = filling;

    filling.updateLayout();
    assert(!filling.isMeasureValid);

    frame.build();
    frame.measure(Size(100, 100));
    frame.arrange(Rect(0, 0, 100, 100));
    assert(frame.desiredSize == Size(40, 20) && filling.actualWidth == 40);

    filling.width = 60;
    assert(!frame.column.isMeasureValid && !frame.isMeasureValid);
    frame.updateLayout();
    assert(frame.desiredSize == Size(60, 20) && filling.actualWidth == 60);
}

unittest
{
    // An event from inside a frame comes from the frame, for whoever is outside.
    // What is in the frame is not a part of it, and is seen from everywhere.
    static struct Heard { Element sender, source, original; }

    auto outer = new TestFrame;
    auto frame = new TestFrame;
    auto filling = new Element;
    outer.build();
    frame.build();
    outer.filling = frame;
    frame.filling = filling;

    Heard[] heard;
    immutable bubbling = RoutedEvent.register("testFromInside", RoutingStrategy.bubble, getRtti!Element());
    immutable tunnelling = RoutedEvent.register("testToInside", RoutingStrategy.tunnel, getRtti!Element());

    foreach (element; [filling, frame.place, frame.column, frame, outer.place, outer.column, outer])
        foreach (event; [bubbling, tunnelling])
            element.addEventHandler(event, (Element sender, RoutedEventArgs args) {
                heard ~= Heard(sender, args.source, args.originalSource);
            });

    frame.place.raiseEvent(new RoutedEventArgs(bubbling));
    assert(heard == [Heard(frame.place, frame.place, frame.place),
                     Heard(frame.column, frame.place, frame.place),
                     Heard(frame, frame, frame.place),
                     Heard(outer.place, frame, frame.place),
                     Heard(outer.column, frame, frame.place),
                     Heard(outer, frame, frame.place)]);

    heard = null;
    frame.column.raiseEvent(new RoutedEventArgs(tunnelling));
    assert(heard == [Heard(outer, frame, frame.column),
                     Heard(outer.column, frame, frame.column),
                     Heard(outer.place, frame, frame.column),
                     Heard(frame, frame, frame.column),
                     Heard(frame.column, frame.column, frame.column)]);

    heard = null;
    filling.raiseEvent(new RoutedEventArgs(bubbling));
    assert(heard.length == 7);
    foreach (ref stop; heard)
        assert(stop.source is filling && stop.original is filling);

    // From the parts of the outer one the frame inside is no part.
    heard = null;
    outer.column.raiseEvent(new RoutedEventArgs(bubbling));
    assert(heard == [Heard(outer.column, outer.column, outer.column),
                     Heard(outer, outer, outer.column)]);
}

/// Elements keeps the parent of every element in step with the collection.
unittest
{
    import std.algorithm.comparison : equal;
    import std.exception : assertThrown;

    auto owner = new Element;
    auto c = new Elements(owner);
    auto x = new Element;
    auto y = new Element;
    auto z = new Element;

    c.add(x);
    c.insertBefore(y, x);
    c.insertAfter(z, y);
    assert(c[].equal!"a is b"([y, z, x]));
    assert(x.parent is owner && y.parent is owner && z.parent is owner);
    assert(c.indexOf(x) == 2);

    // one element, one parent
    assertThrown!ElementParentException(c.add(x));
    assertThrown!ElementParentException(new Elements(new Element).add(x));
    assertThrown!NullElementException(c.add(cast(Element) null));
    assertThrown!ElementParentException(c[0 .. 2] = new Element);
    assertThrown!ElementNotFoundException(c.remove(new Element));
    assert(c.length == 3);

    // replacing releases the element that was there
    auto w = new Element;
    c[1] = w;
    assert(z.parent is null);
    assert(w.parent is owner);

    // the parent is still set in beforeRemove and already reset in removed
    Element watched = w;
    bool before, after, veto;

    void handler(OperationKind kind, ChangedEventArgs args)
    {
        if (kind == OperationKind.beforeRemove)
        {
            before = watched.parent is owner && c.contains(watched);
            if (veto)
                throw new Exception("no");
        }
        else if (kind == OperationKind.removed)
        {
            after = watched.parent is null && !c.contains(watched)
                    && args.removedItems[0].get!Element is watched;
        }
    }

    c.onChanged ~= &handler;

    veto = true;
    assertThrown(c.remove(w));
    assert(before && !after);
    assert(w.parent is owner && c.length == 3);

    veto = false;
    c.remove(w);
    assert(after);
    assert(c[].equal!"a is b"([y, x]));

    c.onChanged -= &handler;

    // assigning an array may reuse the current elements, but not repeat them
    c = [x, z, y];
    assert(c[].equal!"a is b"([x, z, y]));
    assertThrown!ElementParentException(c = [w, w]);
    assert(c[].equal!"a is b"([x, z, y]));
    assert(w.parent is null);

    c.clear();
    assert(x.parent is null && y.parent is null && z.parent is null);
}

/// The tree stays acyclic: neither the owner nor its ancestors can be added.
unittest
{
    import std.exception : assertThrown;

    auto root = new Element;
    auto middle = new Element;
    auto leaf = new Element;
    auto rootItems = new Elements(root);
    auto middleItems = new Elements(middle);
    auto leafItems = new Elements(leaf);

    rootItems.add(middle);
    middleItems.add(leaf);

    // root has no parent, so only the ancestor check can stop it
    assertThrown!ElementParentException(leafItems.add(root));
    assertThrown!ElementParentException(leafItems.insert(root, 0));
    assertThrown!ElementParentException(rootItems.add(root));

    auto spare = new Element;
    leafItems.add(spare);
    assertThrown!ElementParentException(leafItems[0] = root);
    assertThrown!ElementParentException(leafItems = [spare, root]);
    assert(leafItems.length == 1 && leafItems[0] is spare);
    assert(spare.parent is leaf);
    assert(root.parent is null);
}

/**
 * Read-only, indexable forward range over an element's children.
 */
struct ChildrenView
{
   /**
    * A view over the given elements.
    *
    * The array is kept, not copied, so whoever hands one over must not write to
    * it afterwards: a container whose children change makes a new array and
    * leaves the old one to the views that are still walking it.
    */
    this(Element[] items) pure nothrow @nogc
    {
        _items = items;
    }

    @property size_t length() const pure nothrow @nogc
    {
        return _items.length;
    }

    @property bool empty() const pure nothrow @nogc
    {
        return _items.length == 0;
    }

    @property Element front() pure nothrow @nogc
    {
        return _items[0];
    }

    void popFront() pure nothrow @nogc
    {
        _items = _items[1 .. $];
    }

    @property ChildrenView save() pure nothrow @nogc
    {
        return this;
    }

    Element opIndex(size_t index) pure nothrow @nogc
    {
        return _items[index];
    }

    size_t opDollar() const pure nothrow @nogc
    {
        return _items.length;
    }

    private Element[] _items;
}

/**
 * Where a container of one keeps its child: a border, a control with content.
 *
 * It is written by Element.replaceChild and by nothing else, which also notes
 * down what kind of child it is, and what the container answers with is read
 * from it:
 * ---
 * final @property inout(Element) child() inout { return _child.element; }
 * final @property void child(Element value) { replaceChild(_child, value); }
 *
 * override @property ChildrenView logicalChildren() { return _child.view; }
 * override @property size_t childCount() const { return _child.count; }
 * protected override void detachChild(Element) { child = null; }
 *
 * private OnlyChild _child;
 * ---
 */
struct OnlyChild
{
    private this(Element element, Link link) pure nothrow
    {
        // A new array every time: somebody may still be walking the old one.
        // It is there so that walking the tree allocates nothing.
        if (element !is null)
            _items = [element];

        _link = link;
    }

    /// The child, or null for none.
    @property inout(Element) element() inout pure nothrow @safe @nogc
    {
        return _items.length ? _items[0] : null;
    }

    /// The child as the tree sees it; see Element.logicalChildren.
    @property ChildrenView view() pure nothrow @nogc
    {
        return ChildrenView(_items);
    }

    /// One or none; see Element.childCount.
    @property size_t count() const pure nothrow @safe @nogc
    {
        return _items.length;
    }

    /// Whether there is a child, and it is one of this kind.
    bool has(Link link) const pure nothrow @safe @nogc
    {
        return _items.length != 0 && (_link & link) == link;
    }

    private Element[] _items;
    private Link      _link;
}

/**
 * Forward range over an element's ancestors, nearest first.
 */
struct AncestorRange
{
    @property bool empty() const pure nothrow @nogc
    {
        return _current is null;
    }

    @property Element front() pure nothrow @nogc
    {
        return _current;
    }

    void popFront() pure nothrow @nogc
    {
        _current = _current.above;
    }

    @property AncestorRange save() pure nothrow @nogc
    {
        return this;
    }

    private Element _current;
}

/**
 * Input range performing a depth-first pre-order walk of a subtree.
 */
struct DescendantRange
{
    @property bool empty() const pure nothrow @nogc
    {
        return _stack.length == 0;
    }

    @property Element front() pure nothrow @nogc
    {
        return _stack[$ - 1];
    }

    void popFront()
    {
        auto node = _stack[$ - 1];
        _stack = _stack[0 .. $ - 1];

        push(node);
    }

    /// Puts the children of a node on the stack, the first one on top.
    private void push(Element node)
    {
        auto view = node.below;

        foreach_reverse (i; 0 .. view.length)
            _stack ~= view[i];
    }

    private Element[] _stack;
}

unittest
{
    import std.exception : assertThrown;
    import std.algorithm : equal;

    auto root = new TestContainer;
    auto a = new TestContainer;
    auto b = new TestContainer;
    auto c = new TestContainer;

    root.children.add(a);
    root.children.add(b);
    a.children.add(c);

    // Structure
    assert(root.parent is null);
    assert(a.parent is root);
    assert(b.parent is root);
    assert(c.parent is a);
    assert(root.childCount == 2);
    assert(root.children[0] is a);
    assert(root.children[1] is b);
    assert(root.children[$ - 1] is b);
    assert(c.root is root);
    assert(root.root is root);

    // Invariants
    assertThrown(root.children.add(null));   // null child
    assertThrown(root.children.add(a));      // already a child of this element
    assertThrown(b.children.add(a));         // already parented elsewhere
    assertThrown(c.children.add(root));      // would create a cycle
    {
        auto solo = new TestContainer;
        assertThrown(solo.children.add(solo)); // self as child
    }
    assertThrown(root.children.remove(c));   // not a direct child
    assertThrown(root.children.remove(null));

    // Traversal
    assert(c.ancestors.equal([a, root]));
    assert(root.ancestors.empty);
    assert(root.descendants.equal([a, c, b])); // depth-first pre-order
    assert(c.descendants.empty);

    // Ancestry predicates
    assert(root.isAncestorOf(c));
    assert(root.isAncestorOf(a));
    assert(!c.isAncestorOf(root));
    assert(!root.isAncestorOf(root));
    assert(c.isDescendantOf(root));
    assert(!root.isDescendantOf(c));
    assert(!root.isAncestorOf(null));

    // Removal clears the parent link but keeps the child's subtree
    root.children.remove(b);
    assert(b.parent is null);
    assert(root.childCount == 1);
    assert(c.parent is a); // untouched

    // detach()
    c.detach();
    assert(c.parent is null);
    assert(a.childCount == 0);
    c.detach(); // no-op on a root

    // Inserting puts a child where it was asked to go
    root.children.insert(b, 0);
    assert(root.children[0] is b);
    assert(root.children[1] is a);

    // Clearing detaches every child
    root.children.add(c);
    root.children.clear();
    assert(root.childCount == 0);
    assert(a.parent is null);
    assert(b.parent is null);
    assert(c.parent is null);
}

unittest
{
    // An element that is not a container has no children, and says so to
    // everything that walks a tree.
    auto lone = new Element;

    assert(lone.childCount == 0);
    assert(lone.logicalChildren.empty);
    assert(lone.descendants.empty);
    assert(lone.visualChildCount == 0);
}

unittest
{
    // The rules hold for a container that keeps its children its own way, and
    // a refusal comes before anything has changed.
    import std.exception : assertThrown;

    static class Pair : Element
    {
        void take(Element child) { adoptChild(child); }
    }

    auto top = new TestContainer;
    auto pair = new Pair;
    auto child = new Element;
    top.children.add(pair);

    assertThrown!NullElementException(pair.take(null));
    assertThrown!ElementParentException(pair.take(pair));
    assertThrown!ElementParentException(pair.take(top));
    assert(pair.parent is top && top.parent is null);

    pair.take(child);
    assert(child.parent is pair);
    assertThrown!ElementParentException(pair.take(child));
    assertThrown!ElementParentException(top.children.add(child));

    // This one takes children and never said how to give one back.  That is
    // reported, and not passed over as if the child had left.
    assertThrown!Exception(child.detach());
    assert(child.parent is pair);
}

unittest
{
    // Attach/detach hooks fire after the state change, with the right peer.
    static class Probe : Element
    {
        int attachedCount;
        int detachedCount;
        Element seenParent;
        Element seenOldParent;
        bool parentWasSetInHook;

        protected override void onAttached(Element parent)
        {
            attachedCount++;
            seenParent = parent;
            parentWasSetInHook = (this.parent is parent);
        }

        protected override void onDetached(Element oldParent)
        {
            detachedCount++;
            seenOldParent = oldParent;
        }
    }

    auto host = new TestContainer;
    auto probe = new Probe;

    host.children.add(probe);
    assert(probe.attachedCount == 1);
    assert(probe.seenParent is host);
    assert(probe.parentWasSetInHook); // state updated before the hook runs

    host.children.remove(probe);
    assert(probe.detachedCount == 1);
    assert(probe.seenOldParent is host);
    assert(probe.parent is null);

    host.children.add(probe);
    probe.detach();
    assert(probe.attachedCount == 2);
    assert(probe.detachedCount == 2);

    // Clearing fires the hook too
    host.children.add(probe);
    host.children.clear();
    assert(probe.detachedCount == 3);
}

unittest
{
    import cherry.core.property;
    import cherry.core.rtti;
    import cherry.core.value;

    static class Label : Element
    {
    }

    PropertyMetadata inheritingMeta;
    inheritingMeta.defaultValue = Value(10);
    inheritingMeta.inherits = true;
    auto sizeProperty = Property.register("inheritedSize", getRtti!int(), getRtti!Label(), inheritingMeta);

    PropertyMetadata plainMeta;
    plainMeta.defaultValue = Value(7);
    auto plainProperty = Property.register("plainSize", getRtti!int(), getRtti!Label(), plainMeta);

    auto root  = new TestContainer;
    auto panel = new TestContainer;
    auto label = new Label;
    root.children.add(panel);
    panel.children.add(label);

    // Nothing set anywhere: the element's own effective default.
    assert(label.getValue(sizeProperty).get!int == 10);

    // A value on a distant ancestor is inherited across levels.
    root.setValue(sizeProperty, Value(20));
    assert(label.getValue(sizeProperty).get!int == 20);
    assert(!label.hasLocalValue(sizeProperty));

    // The nearest ancestor wins.
    panel.setValue(sizeProperty, Value(30));
    assert(label.getValue(sizeProperty).get!int == 30);

    // A local value beats inheritance; ancestors are unaffected.
    label.setValue(sizeProperty, Value(40));
    assert(label.getValue(sizeProperty).get!int == 40);
    assert(panel.getValue(sizeProperty).get!int == 30);

    // Clearing the local value falls back to inheritance.
    label.clearValue(sizeProperty);
    assert(label.getValue(sizeProperty).get!int == 30);

    // A valueless ancestor is skipped, not treated as a source.
    panel.clearValue(sizeProperty);
    assert(label.getValue(sizeProperty).get!int == 20);

    // Detaching the subtree cuts the inheritance chain...
    panel.detach();
    assert(label.getValue(sizeProperty).get!int == 10);

    // ...and re-attaching restores it.
    root.children.add(panel);
    assert(label.getValue(sizeProperty).get!int == 20);

    // Non-inheriting properties never flow down the tree.
    root.setValue(plainProperty, Value(99));
    assert(label.getValue(plainProperty).get!int == 7);
}

unittest
{
    import cherry.platform.render : RecordingContext;

    // The render walk visits the subtree in depth-first pre-order, so
    // parents paint under their children.
    static string[] renderLog;

    static class Painter : TestContainer
    {
        string tag;

        this(string tag)
        {
            this.tag = tag;
        }

        protected override void onRender(DrawingContext context)
        {
            renderLog ~= tag;
        }
    }

    auto root = new Painter("root");
    auto a = new Painter("a");
    auto b = new Painter("b");
    auto c = new Painter("c");
    root.children.add(a);
    root.children.add(b);
    a.children.add(c);

    renderLog = null;
    root.renderSubtree(new RecordingContext);
    assert(renderLog == ["root", "a", "c", "b"]);
}

unittest
{
    import std.math : isNaN;

    // A size starts out unset.  "No width of my own" is a state rather than a
    // number, and it is the one every element begins in.
    auto element = new Element;

    assert(!element.isWidthSet);
    assert(!element.isHeightSet);
    assert(element.width.isNaN, "an unset width reads as NaN at the boundary");
    assert(element.getValue(Element.widthProperty).empty, "and as nothing at all in the store");

    element.width = 120;
    assert(element.isWidthSet);
    assert(element.width == 120);

    element.clearValue(Element.widthProperty);
    assert(!element.isWidthSet, "clearing hands the decision back to the layout");
    assert(element.width.isNaN);
}

unittest
{
    // Measure: an element with nothing in it asks for nothing, and a size of
    // its own is a demand rather than a preference.
    auto bare = new Element;
    bare.measure(Size(500, 400));
    assert(bare.desiredSize == Size(0, 0));
    assert(bare.unclippedDesiredSize == Size(0, 0));

    auto sized = new Element;
    sized.width = 200;
    sized.height = 100;
    sized.measure(Size(500, 400));
    assert(sized.desiredSize == Size(200, 100));
    assert(sized.unclippedDesiredSize == Size(200, 100),
           "it fitted, so there is nothing for the two to disagree about");

    // One that does not fit is not told it fits, and neither is its parent.
    // What comes back can never exceed what was offered, so a panel adding its
    // children up is adding up sizes that fit in the room it has -- and the
    // demand is not lost, it is on the record next door, which is where
    // arrange goes to find it.
    sized.width = 900;
    sized.measure(Size(500, 400));
    assert(sized.desiredSize.width == 500, "the parent hears only what it offered");
    assert(sized.unclippedDesiredSize.width == 900, "and what was really wanted survives");
    assert(sized.desiredSize.height == 100, "the axis that fitted is untouched");
}

unittest
{
    // What an element is measured against: its own size where it has one, and
    // what the parent offered everywhere else.
    static class Probe : Element
    {
        Size seenAvailable;

        protected override Size measureOverride(Size availableSize)
        {
            seenAvailable = availableSize;
            return Size(0, 0);
        }
    }

    auto probe = new Probe;

    probe.measure(Size(500, 400));
    assert(probe.seenAvailable == Size(500, 400), "with no size of its own, all of it");

    probe.width = 200;
    probe.measure(Size(500, 400));
    assert(probe.seenAvailable == Size(200, 400), "the width it demanded, the height it was offered");
}

unittest
{
    // An element with no layout of its own asks for as much as its largest
    // child needs -- in each dimension separately, so two children can each
    // decide one of them.
    auto parent = new TestContainer;
    auto tall = new Element;
    auto wide = new Element;

    tall.width = 50;
    tall.height = 300;
    wide.width = 200;
    wide.height = 80;

    parent.children.add(tall);
    parent.children.add(wide);
    parent.measure(Size(1000, 1000));

    assert(parent.desiredSize == Size(200, 300));
}

unittest
{
    import std.exception : assertThrown;

    // Arrange settles the actual size, and nothing else may: the key lives
    // inside Element, so the property reads everywhere and writes nowhere.
    auto element = new Element;
    assert(element.actualWidth == 0 && element.actualHeight == 0);

    element.arrange(Rect(10, 20, 300, 150));

    assert(element.actualWidth == 300);
    assert(element.actualHeight == 150);
    assert(element.arrangedRect == Rect(10, 20, 300, 150));

    assertThrown(element.setValue(Element.actualWidthProperty, Value(999.0f)));
    assert(element.actualWidth == 300);
}

unittest
{
    // onSizeChanged reports a change, only a change, and only its own.
    auto parent = new TestContainer;
    auto child = new Element;
    parent.children.add(child);

    int parentSeen;
    int childSeen;
    SizeChangedEventArgs last;

    parent.onSizeChanged ~= (Element sender, RoutedEventArgs args) {
        parentSeen++;
        last = cast(SizeChangedEventArgs) args;
    };
    child.onSizeChanged ~= (Element sender, RoutedEventArgs args) { childSeen++; };

    parent.arrange(Rect(0, 0, 200, 100));
    assert(parentSeen == 1);
    assert(last.previousSize == Size(0, 0));
    assert(last.newSize == Size(200, 100));
    assert(last.widthChanged && last.heightChanged);
    assert(childSeen == 1, "the default arrange passes the whole rectangle down");

    // The same size again is not news.
    parent.arrange(Rect(0, 0, 200, 100));
    assert(parentSeen == 1);
    assert(childSeen == 1);

    // One dimension moving is reported as one dimension moving.
    parent.arrange(Rect(0, 0, 200, 130));
    assert(parentSeen == 2);
    assert(!last.widthChanged && last.heightChanged);
    assert(last.previousSize == Size(200, 100) && last.newSize == Size(200, 130));

    // And the event is direct: a child resizing is the child's business, so
    // it does not travel up to a parent that did not resize.
    auto parentBefore = parentSeen;
    child.arrange(Rect(0, 0, 40, 40));
    assert(childSeen == 3, "the two parent passes that moved it, and this one");
    assert(parentSeen == parentBefore);
}

version (unittest)
{
   /*
    * Counts the passes it is put through, which is how the tests below tell
    * work that was done from work that was skipped.
    */
    private static class Counter : TestContainer
    {
        int measures;
        int arranges;

        protected override Size measureOverride(Size availableSize)
        {
            measures++;
            return super.measureOverride(availableSize);
        }

        protected override Size arrangeOverride(Size finalSize)
        {
            arranges++;
            return super.arrangeOverride(finalSize);
        }
    }
}

unittest
{
    // Measuring is skipped when it is clean and the question has not changed,
    // which is the whole economy of an incremental pass.
    auto c = new Counter;

    c.measure(Size(500, 400));
    assert(c.measures == 1);

    c.measure(Size(500, 400));
    assert(c.measures == 1, "same question, same answer, nobody asked again");

    // A different question has to be put, clean or not.
    c.measure(Size(300, 400));
    assert(c.measures == 2);

    // And a dirty element answers again even to the question it just answered.
    c.invalidateMeasure();
    c.measure(Size(300, 400));
    assert(c.measures == 3);
}

unittest
{
    // Arranging skips on the same terms, and both halves of the rule are load
    // bearing: clean alone would refuse to move an element, the same rectangle
    // alone would refuse to re-place one whose content changed.
    auto c = new Counter;

    c.arrange(Rect(0, 0, 200, 100));
    assert(c.arranges == 1);

    c.arrange(Rect(0, 0, 200, 100));
    assert(c.arranges == 1, "clean, and nowhere new to go");

    c.arrange(Rect(0, 0, 200, 130));
    assert(c.arranges == 2, "clean, but somewhere new to go");

    c.invalidateArrange();
    c.arrange(Rect(0, 0, 200, 130));
    assert(c.arranges == 3, "nowhere new to go, but something changed underneath");
}

unittest
{
    // What a handler asks for while its parent is still placing children is
    // left standing when the parent is done.  The parent has passed some of
    // them already, by numbers the handler has just changed.
    auto parent = new Counter;
    auto child = new Element;
    parent.children.add(child);

    void layOut(float height)
    {
        parent.measure(Size(200, 100));
        parent.arrange(Rect(0, 0, 200, height));
    }

    layOut(100);
    assert(parent.isMeasureValid && parent.isArrangeValid);

    bool asked;
    child.onSizeChanged ~= (Element sender, RoutedEventArgs args) {
        if (!asked)
            parent.invalidateArrange();
        asked = true;
    };

    layOut(130);
    assert(asked && !parent.isArrangeValid, "still owed a second look");

    immutable before = parent.arranges;
    layOut(130);
    assert(parent.arranges == before + 1, "the same rectangle, and it is looked at again");
    assert(parent.isArrangeValid, "and that settles it");
}

unittest
{
    // The same for a child the walk had yet to reach: it is placed by the size
    // it had before the handler changed it, and that must not pass for an
    // answer to the new one.
    auto parent = new TestContainer;
    auto first = new Element;
    auto second = new Element;
    parent.children.add(first);
    parent.children.add(second);
    second.horizontalAlignment = HorizontalAlignment.left;
    second.width = 40;

    void layOut(float height)
    {
        parent.measure(Size(200, 100));
        parent.arrange(Rect(0, 0, 200, height));
    }

    layOut(100);
    assert(second.actualWidth == 40);

    first.onSizeChanged ~= (Element sender, RoutedEventArgs args) { second.width = 90; };

    layOut(130);
    layOut(130);
    assert(second.actualWidth == 90);
}

unittest
{
    // An element measured afresh is placed afresh, even in the rectangle it
    // already has.  A different offer can change what it needs without anyone
    // having invalidated it -- text folds at another width -- and what it
    // needs is half of what decides its size.
    static class Folding : Element
    {
        protected override Size measureOverride(Size availableSize)
        {
            return Size(10, availableSize.width < 100 ? 40 : 20);
        }
    }

    auto e = new Folding;
    e.verticalAlignment = VerticalAlignment.top;

    e.measure(Size(200, 100));
    e.arrange(Rect(0, 0, 200, 100));
    assert(e.actualHeight == 20);

    e.measure(Size(50, 100));
    e.arrange(Rect(0, 0, 200, 100));
    assert(e.actualHeight == 40);
}

unittest
{
    // An arrangeOverride that throws leaves its element out of date, so the
    // next pass places it rather than taking the rectangle for an answer.
    import std.exception : assertThrown;

    static class Brittle : Element
    {
        bool broken = true;

        protected override Size arrangeOverride(Size finalSize)
        {
            if (broken)
                throw new Exception("arrangeOverride said no");

            return super.arrangeOverride(finalSize);
        }
    }

    auto e = new Brittle;

    assertThrown(e.arrange(Rect(0, 0, 200, 100)));
    assert(!e.isArrangeValid);

    e.broken = false;
    e.arrange(Rect(0, 0, 200, 100));
    assert(e.isArrangeValid && e.actualWidth == 200);
}

unittest
{
    // A collapsed element costs nothing and is asked nothing.  The sizes it was
    // given are still there, waiting -- they are simply not what it answers.
    auto c = new Counter;
    c.width = 120;
    c.height = 60;
    c.minWidth = 80;
    c.margin = Thickness(10);
    c.visible = false;

    c.measure(Size(500, 400));

    assert(c.desiredSize == Size(0, 0), "nothing, margin and minimum included");
    assert(c.unclippedDesiredSize == Size(0, 0));
    assert(c.measures == 0, "measureOverride is what reaches the children, and it did not run");

    c.arrange(Rect(30, 40, 200, 100));

    assert(c.arranges == 0);
    assert(c.arrangedRect == Rect(30, 40, 0, 0), "placed at the slot's corner, covering nothing");
    assert(c.arrangedRect.empty);
    assert(c.actualWidth == 0 && c.actualHeight == 0);
}

unittest
{
    // And coming back is not a special case: the size it had is the size it has
    // again, because visible marks the measure stale on its way through.
    auto c = new Counter;
    c.width = 120;
    c.height = 60;

    // Pinned to a corner, because an element with both sizes fixed cannot
    // stretch and the default alignment would centre it in the slot -- which
    // is correct, and would make the placement below say nothing about
    // visibility.
    c.horizontalAlignment = HorizontalAlignment.left;
    c.verticalAlignment = VerticalAlignment.top;

    c.measure(Size(500, 400));
    c.arrange(Rect(0, 0, 500, 400));
    assert(c.desiredSize == Size(120, 60));

    c.visible = false;
    assert(!c.isMeasureValid, "which is what makes the pass below happen at all");

    c.measure(Size(500, 400));
    c.arrange(Rect(0, 0, 500, 400));
    assert(c.desiredSize == Size(0, 0));

    c.visible = true;
    assert(!c.isMeasureValid);

    c.measure(Size(500, 400));
    c.arrange(Rect(0, 0, 500, 400));
    assert(c.desiredSize == Size(120, 60), "the same question, and the old answer back");
    assert(c.arrangedRect == Rect(0, 0, 120, 60));
}

unittest
{
    // Collapsing a child is the parent's business: what it measured itself
    // against has gone, so its own answer is stale.
    auto parent = new Counter;
    auto child = new Counter;
    child.width = 50;
    child.height = 20;
    parent.children.add(child);

    parent.measure(Size(200, 100));
    parent.arrange(Rect(0, 0, 200, 100));
    assert(parent.isMeasureValid);

    child.visible = false;
    assert(!parent.isMeasureValid, "the walk up from the child reaches it");
}

unittest
{
    // An element that did not fit is drawn only where there was room for it.
    //
    // Its size is untouched -- arrange never squeezes -- so this clip is the
    // whole of what keeps an element that outgrew its slot off whatever the
    // parent has beside it.
    auto parent = new TestContainer;
    auto child = new Element;
    parent.children.add(child);

    child.width = 200;
    child.height = 50;
    child.horizontalAlignment = HorizontalAlignment.left;
    child.verticalAlignment = VerticalAlignment.top;

    parent.measure(Size(500, 500));
    parent.arrange(Rect(0, 0, 500, 500));

    Rect granted;
    assert(!child.layoutClip(granted), "room to spare, so nothing holds it anywhere");

    auto context = new RecordingContext;
    parent.renderSubtree(context);
    assert(context.clips.length == 0, "and the ordinary case pays nothing");

    // Now less than half the width it needs.
    parent.invalidateMeasure();
    parent.measure(Size(80, 500));
    parent.arrange(Rect(0, 0, 80, 500));

    assert(child.arrangedRect == Rect(0, 0, 200, 50), "the size it asked for, as always");
    assert(child.layoutClip(granted));
    assert(granted == Rect(0, 0, 80, 500), "the room the parent really granted");

    context = new RecordingContext;
    parent.renderSubtree(context);
    assert(context.clips == [Rect(0, 0, 80, 500)]);
    assert(context.clipDepth == 0, "and it came off again");
}

unittest
{
    // What the layout cut away is not there to be clicked either.
    auto parent = new TestContainer;
    auto child = new Element;
    parent.children.add(child);

    child.width = 200;
    child.height = 50;
    child.horizontalAlignment = HorizontalAlignment.left;
    child.verticalAlignment = VerticalAlignment.top;

    parent.measure(Size(80, 500));
    parent.arrange(Rect(0, 0, 80, 500));

    assert(parent.hitTest(Point(40, 20)) is child, "where it shows");
    assert(parent.hitTest(Point(120, 20)) is null,
           "and where it was cut there is nothing, not even the part that draws there");
}

unittest
{
    // Invalidating a measure travels up: a child that may want a different
    // size changes what its parent wants.  Invalidating an arrange does not --
    // where a child ends up does not move its parent.
    auto root = new TestContainer;
    auto middle = new TestContainer;
    auto leaf = new Element;
    root.children.add(middle);
    middle.children.add(leaf);

    root.measure(Size(500, 400));
    root.arrange(Rect(0, 0, 500, 400));
    assert(root.isMeasureValid && middle.isMeasureValid && leaf.isMeasureValid);
    assert(root.isArrangeValid && middle.isArrangeValid && leaf.isArrangeValid);

    leaf.invalidateMeasure();
    assert(!leaf.isMeasureValid && !middle.isMeasureValid && !root.isMeasureValid);
    assert(!leaf.isArrangeValid, "a size to work out again is a size to place again");
    assert(!middle.isArrangeValid && !root.isArrangeValid);

    root.measure(Size(500, 400));
    root.arrange(Rect(0, 0, 500, 400));

    leaf.invalidateArrange();
    assert(!leaf.isArrangeValid);
    assert(middle.isArrangeValid && root.isArrangeValid, "and it stops there");
    assert(leaf.isMeasureValid, "the size it asked for is still the size it asks for");
}

unittest
{
    // The invariant the arrange skip rests on: measuring settles the size and
    // nothing else, so an element that has been measured is still waiting to
    // be placed.
    auto e = new Element;
    e.measure(Size(500, 400));

    assert(e.isMeasureValid);
    assert(!e.isArrangeValid, "measuring never says where anything goes");
}

unittest
{
    // What the affectsMeasure family is for: the flags are declared once at
    // registration and every element honours them.
    static class Flagged : Element
    {
        shared static this()
        {
            PropertyMetadata measureMeta;
            measureMeta.defaultValue = Value(0);
            measureMeta.affectsMeasure = true;

            PropertyMetadata arrangeMeta;
            arrangeMeta.defaultValue = Value(0);
            arrangeMeta.affectsArrange = true;

            PropertyMetadata plainMeta;
            plainMeta.defaultValue = Value(0);

            sizingProperty = Property.register("sizing", getRtti!int(), getRtti!Flagged(), measureMeta);
            placingProperty = Property.register("placing", getRtti!int(), getRtti!Flagged(), arrangeMeta);
            idleProperty = Property.register("idle", getRtti!int(), getRtti!Flagged(), plainMeta);
        }

        static immutable(Property) sizingProperty;
        static immutable(Property) placingProperty;
        static immutable(Property) idleProperty;
    }

    auto parent = new TestContainer;
    auto e = new Flagged;
    parent.children.add(e);

    // Puts the pair back into a known clean state.  Both are invalidated
    // first, because a clean parent stops at its own early-out and never
    // reaches a dirty child -- which is exactly why a layout pass starts at
    // the topmost element that is out of date rather than at the root.
    void settle()
    {
        e.invalidateMeasure();
        parent.measure(Size(500, 400));
        parent.arrange(Rect(0, 0, 500, 400));
        assert(parent.isMeasureValid && parent.isArrangeValid);
        assert(e.isMeasureValid && e.isArrangeValid);
    }

    settle();
    e.setValue(Flagged.sizingProperty, Value(1));
    assert(!e.isMeasureValid && !e.isArrangeValid);
    assert(!parent.isMeasureValid, "and the parent hears about it");

    settle();
    e.setValue(Flagged.placingProperty, Value(1));
    assert(e.isMeasureValid, "placing it somewhere else does not resize it");
    assert(!e.isArrangeValid);
    assert(parent.isArrangeValid, "and its parent stays where it is");

    settle();
    e.setValue(Flagged.idleProperty, Value(1));
    assert(e.isMeasureValid && e.isArrangeValid, "a property that claims nothing costs nothing");

    // Width carries affectsMeasure, which is what makes assigning one mean
    // something at all.
    settle();
    e.width = 200;
    assert(!e.isMeasureValid && !parent.isMeasureValid);

    // And so does taking it away again.
    settle();
    e.clearValue(Element.widthProperty);
    assert(!e.isMeasureValid, "reverting a size is a size change like any other");
}

unittest
{
    // A tree that changes shape has to be laid out again: what a parent asks
    // for is worked out from its children, so the set of them is an input.
    auto parent = new TestContainer;
    auto first = new Element;
    auto second = new Element;

    void settle()
    {
        first.invalidateMeasure();
        second.invalidateMeasure();
        parent.invalidateMeasure();
        parent.measure(Size(500, 400));
        parent.arrange(Rect(0, 0, 500, 400));
    }

    parent.children.add(first);
    settle();
    assert(parent.isMeasureValid);

    parent.children.add(second);
    assert(!parent.isMeasureValid, "one more child to account for");
    assert(!second.isMeasureValid, "and it has never been measured under this parent");

    settle();
    parent.children.remove(second);
    assert(!parent.isMeasureValid, "one fewer");

    settle();
    parent.children.clear();
    assert(!parent.isMeasureValid);

    // Clearing nothing changes nothing.
    settle();
    parent.children.clear();
    assert(parent.isMeasureValid);
}

unittest
{
    // An element that leaves the tree is marked, but has nowhere to be laid
    // out until it joins one again -- and joining one is what brings a pass
    // down to it.
    auto parent = new TestContainer;
    auto child = new Element;
    parent.children.add(child);

    parent.measure(Size(500, 400));
    parent.arrange(Rect(0, 0, 500, 400));
    assert(child.isMeasureValid && child.isArrangeValid);

    parent.children.remove(child);
    assert(!child.isMeasureValid && !child.isArrangeValid);

    // Back in, and measured again under whoever has it now.
    auto adopter = new TestContainer;
    adopter.children.add(child);
    adopter.measure(Size(120, 90));
    adopter.arrange(Rect(0, 0, 120, 90));

    assert(child.isMeasureValid && child.isArrangeValid);
    assert(child.arrangedRect == Rect(0, 0, 120, 90));
}

unittest
{
    // An enum-typed property, which is a first for this framework: the RTTI of
    // an enum is that enum and nothing else, so the integer behind it will not
    // do -- exactly as in D itself.
    import std.exception : assertThrown;

    auto e = new Element;

    assert(e.horizontalAlignment == HorizontalAlignment.stretch,
           "the default the registration declared, which is not the enum's own .init");
    assert(HorizontalAlignment.init == HorizontalAlignment.left,
           "those two differ on purpose");
    assert(e.getValue(Element.horizontalAlignmentProperty).get!HorizontalAlignment
           == HorizontalAlignment.stretch);

    e.horizontalAlignment = HorizontalAlignment.right;
    assert(e.horizontalAlignment == HorizontalAlignment.right);
    assert(e.hasLocalValue(Element.horizontalAlignmentProperty));

    assertThrown(e.setValue(Element.horizontalAlignmentProperty, Value(0)));
    assert(e.horizontalAlignment == HorizontalAlignment.right, "and the refused write left it alone");

    e.clearValue(Element.horizontalAlignmentProperty);
    assert(e.horizontalAlignment == HorizontalAlignment.stretch);

    e.verticalAlignment = VerticalAlignment.bottom;
    assert(e.verticalAlignment == VerticalAlignment.bottom);
    assert(e.horizontalAlignment == HorizontalAlignment.stretch, "the two axes are separate properties");
}

unittest
{
    // A struct-typed property, also a first.  Note what decides whether it
    // changed: the property system compares the stored bytes, not Thickness's
    // own equality, so the same thickness assigned twice is not news.
    auto e = new Element;

    assert(e.margin == Thickness.init);
    assert(!e.hasLocalValue(Element.marginProperty));

    e.margin = Thickness(1, 2, 3, 4);
    assert(e.margin == Thickness(1, 2, 3, 4));
    assert(e.margin.horizontal == 4 && e.margin.vertical == 6);

    e.measure(Size(500, 400));
    e.arrange(Rect(0, 0, 500, 400));
    assert(e.isMeasureValid);

    e.margin = Thickness(1, 2, 3, 4);
    assert(e.isMeasureValid, "the same thickness is not a change");

    e.margin = Thickness(1, 2, 3, 5);
    assert(!e.isMeasureValid, "a different one is");

    e.clearValue(Element.marginProperty);
    assert(e.margin == Thickness.init);
}

unittest
{
    // Which pass each of the new properties asks for.  Sizing bounds change
    // how much room the element wants, so they reach the parent; alignment
    // only moves it inside room it already has, so it does not.
    auto parent = new TestContainer;
    auto e = new Element;
    parent.children.add(e);

    void settle()
    {
        // The child is invalidated first because a clean parent stops at its
        // own early-out and never reaches down.
        e.invalidateMeasure();
        parent.measure(Size(500, 400));
        parent.arrange(Rect(0, 0, 500, 400));
        assert(parent.isMeasureValid && parent.isArrangeValid);
        assert(e.isMeasureValid && e.isArrangeValid);
    }

    settle();
    e.margin = Thickness(4);
    assert(!e.isMeasureValid && !parent.isMeasureValid, "a margin is part of what it costs");

    settle();
    e.minWidth = 30;
    assert(!e.isMeasureValid && !parent.isMeasureValid);

    settle();
    e.maxHeight = 300;
    assert(!e.isMeasureValid && !parent.isMeasureValid);

    settle();
    e.horizontalAlignment = HorizontalAlignment.left;
    assert(e.isMeasureValid, "where it sits does not change how big it is");
    assert(!e.isArrangeValid);
    assert(parent.isMeasureValid && parent.isArrangeValid, "and its parent does not move");

    settle();
    e.verticalAlignment = VerticalAlignment.top;
    assert(e.isMeasureValid && !e.isArrangeValid);
    assert(parent.isArrangeValid);
}

version (unittest)
{
   /*
    * Records the constraint it was measured against and answers with a size
    * fixed in advance, so a test can look at both halves of a measure.
    */
    private static class SizeProbe : Element
    {
        Size seenAvailable;
        Size answer;

        this(Size answer = Size(0, 0))
        {
            this.answer = answer;
        }

        protected override Size measureOverride(Size availableSize)
        {
            seenAvailable = availableSize;
            return answer;
        }
    }
}

unittest
{
    // The margin comes out of the room on offer and goes back onto the answer.
    auto p = new SizeProbe(Size(100, 50));
    p.margin = Thickness(10, 20, 30, 40);

    p.measure(Size(500, 400));

    assert(p.seenAvailable == Size(460, 340), "40 of width and 60 of height went to the margin");
    assert(p.unclippedDesiredSize == Size(100, 50), "what the content needed, margin excluded");
    assert(p.desiredSize == Size(140, 110), "what it costs the parent, margin included");
}

unittest
{
    // A margin wider than the room on offer leaves nothing rather than leaving
    // a negative amount, and the answer is still capped at what was offered.
    auto p = new SizeProbe(Size(0, 0));
    p.margin = Thickness(400);

    p.measure(Size(500, 400));

    assert(p.seenAvailable == Size(0, 0), "there is no such thing as minus sixty of width");
    assert(p.desiredSize == Size(500, 400), "and it wants all of what there was");
}

unittest
{
    // Bounds and an explicit width are one range, not rivals.
    auto p = new SizeProbe(Size(0, 0));

    // A minimum raises the question without raising what the parent is told.
    p.minWidth = 100;
    p.measure(Size(50, 400));
    assert(p.seenAvailable.width == 100);
    assert(p.unclippedDesiredSize.width == 100);
    assert(p.desiredSize.width == 50, "the offer still caps the answer");

    // A maximum lowers it.
    p.invalidateMeasure();
    p.minWidth = 0;
    p.maxWidth = 80;
    p.measure(Size(500, 400));
    assert(p.seenAvailable.width == 80);

    // A width of its own collapses the range onto itself.
    p.invalidateMeasure();
    p.maxWidth = 500;
    p.minWidth = 50;
    p.width = 200;
    p.measure(Size(1000, 400));
    assert(p.seenAvailable.width == 200);

    // A maximum pulls that width down.
    p.invalidateMeasure();
    p.width = 900;
    p.maxWidth = 400;
    p.measure(Size(1000, 400));
    assert(p.seenAvailable.width == 400);

    // And a minimum beats a maximum that contradicts it, rather than leaving a
    // range nothing can satisfy.
    p.invalidateMeasure();
    p.clearValue(Element.widthProperty);
    p.minWidth = 300;
    p.maxWidth = 100;
    p.measure(Size(1000, 400));
    assert(p.seenAvailable.width == 300);
}

unittest
{
    // Infinity is how a parent asks "how much would you like?".  It reaches
    // measureOverride only when nothing bounds the element, which is exactly
    // when the question means anything.
    auto p = new SizeProbe(Size(40, 25));

    p.measure(Size(float.infinity, 400));
    assert(p.seenAvailable.width == float.infinity);
    assert(p.desiredSize == Size(40, 25), "nothing infinite comes back out");

    p.invalidateMeasure();
    p.margin = Thickness(10);
    p.measure(Size(float.infinity, 400));
    assert(p.seenAvailable.width == float.infinity, "a finite margin does not dent it");

    p.invalidateMeasure();
    p.margin = Thickness.init;
    p.maxWidth = 120;
    p.measure(Size(float.infinity, 400));
    assert(p.seenAvailable.width == 120, "a maximum is what turns the offer back into a number");

    // And the early-out survives it, which it would not survive for NaN.
    auto c = new Counter;
    c.measure(Size(float.infinity, 400));
    c.measure(Size(float.infinity, 400));
    assert(c.measures == 1);
}

unittest
{
    // The margin insets the element inside the slot it was given, and what it
    // reports as its size is what is left after the inset.
    auto e = new Element;
    e.margin = Thickness(10, 20, 30, 40);

    e.measure(Size(500, 400));
    e.arrange(Rect(0, 0, 500, 400));

    assert(e.actualWidth == 460 && e.actualHeight == 340);
    assert(e.arrangedRect == Rect(10, 20, 460, 340), "in by the left and top margins");
}

version (unittest)
{
    private Element aligned(float w, float h, HorizontalAlignment ha, VerticalAlignment va)
    {
        auto e = new Element;
        e.width = w;
        e.height = h;
        e.horizontalAlignment = ha;
        e.verticalAlignment = va;
        return e;
    }

    private Rect place(Element e)
    {
        e.measure(Size(200, 100));
        e.arrange(Rect(0, 0, 200, 100));
        return e.arrangedRect;
    }
}

unittest
{
    // Where each alignment puts an element that is smaller than its room.
    assert(place(aligned(50, 20, HorizontalAlignment.left, VerticalAlignment.top))
           == Rect(0, 0, 50, 20));
    assert(place(aligned(50, 20, HorizontalAlignment.center, VerticalAlignment.center))
           == Rect(75, 40, 50, 20));
    assert(place(aligned(50, 20, HorizontalAlignment.right, VerticalAlignment.bottom))
           == Rect(150, 80, 50, 20));

    // The axes are independent.
    assert(place(aligned(50, 20, HorizontalAlignment.right, VerticalAlignment.top))
           == Rect(150, 0, 50, 20));

    // Stretch with nothing to insist on takes the whole slot.
    auto bare = new Element;
    assert(place(bare) == Rect(0, 0, 200, 100));

    // And stretch with a size of its own cannot stretch, so it centres.  This
    // is the one a reader does not predict: a width of its own beats stretch,
    // and what stretch does when it cannot stretch is put the element in the
    // middle rather than in a corner.
    assert(place(aligned(50, 20, HorizontalAlignment.stretch, VerticalAlignment.stretch))
           == Rect(75, 40, 50, 20));
}

unittest
{
    // An element too big for its slot overflows it rather than being squeezed
    // into it, and starts at the near corner so that what is cut off is the
    // far side rather than both.
    auto e = new Element;
    e.width = 300;
    e.height = 200;

    e.measure(Size(100, 50));
    assert(e.desiredSize == Size(100, 50), "the parent hears what it offered");
    assert(e.unclippedDesiredSize == Size(300, 200), "arrange hears what was wanted");

    e.arrange(Rect(0, 0, 100, 50));
    assert(e.actualWidth == 300 && e.actualHeight == 200,
           "arranged at what it needed, not at what fitted");
    assert(e.arrangedRect == Rect(0, 0, 300, 200));
}

unittest
{
    // Re-arranging goes back to the slot, not to the placement.  Alignment
    // carries affectsArrange, so re-arranging is exactly what changing one
    // causes -- and passing the placement would walk a right-aligned element
    // across its slot, one pass at a time, until it left the tree.
    auto e = aligned(50, 20, HorizontalAlignment.right, VerticalAlignment.bottom);

    e.measure(Size(200, 100));
    e.arrange(Rect(0, 0, 200, 100));
    assert(e.arrangedRect == Rect(150, 80, 50, 20));

    foreach (_; 0 .. 3)
    {
        e.invalidateArrange();
        e.arrangeAsRoot();
        assert(e.arrangedRect == Rect(150, 80, 50, 20), "the same slot, so the same place");
    }
}

unittest
{
    // And the early-out compares the slot too: an element offered the same
    // slot twice is not arranged twice, however far from that slot's corner
    // its alignment put it.
    auto c = new Counter;
    c.horizontalAlignment = HorizontalAlignment.right;

    c.arrange(Rect(0, 0, 200, 100));
    assert(c.arranges == 1);
    assert(c.arrangedRect.x == 200, "nowhere near the slot's corner");

    c.arrange(Rect(0, 0, 200, 100));
    assert(c.arranges == 1);
}

version (unittest)
{
    import cherry.platform.render : Color, FakeSolidPaint, Point, RecordingContext;

   /*
    * Draws its own bounds, which in its own space start at the origin.  What
    * a test then reads back from the recorder is where those bounds landed.
    */
    private static class Marker : TestContainer
    {
        protected override void onRender(DrawingContext context)
        {
            context.fillRectangle(Rect(0, 0, actualWidth, actualHeight), new FakeSolidPaint(Color.black));
        }
    }
}

unittest
{
    // An element draws at its own origin, and the walk puts it where it
    // belongs.  Two levels of margin, so the spaces nest.
    auto root = new Marker;
    auto a = new Marker;
    auto g = new Marker;
    root.children.add(a);
    a.children.add(g);

    a.margin = Thickness(10);
    g.margin = Thickness(5);

    root.measure(Size(200, 100));
    root.arrange(Rect(0, 0, 200, 100));

    auto ctx = new RecordingContext;
    root.renderSubtree(ctx);

    assert(ctx.entries.length == 3);
    assert(ctx.entries[0].rect == Rect(0, 0, 200, 100));
    assert(ctx.entries[1].rect == Rect(10, 10, 180, 80));
    assert(ctx.entries[2].rect == Rect(15, 15, 170, 70));
    assert(ctx.depth == 0, "and the walk left the stack as it found it");
}

unittest
{
    // The test that earns its place: the only one at tree level that can fail
    // when the composition order is reversed.
    //
    // renderSubtree pushes translations and nothing else, and translations
    // commute -- so a whole tree of nested elements gives the same answer
    // whichever way round the composition goes.  Only something that is not a
    // translation tells them apart, and this pushes a scale from inside an
    // element that has already been moved.
    static class Scaler : Element
    {
        protected override void onRender(DrawingContext context)
        {
            context.pushTransform(Matrix.scaling(2, 2));
            context.fillRectangle(Rect(10, 10, 20, 20), new FakeSolidPaint(Color.black));
            context.popTransform();
        }
    }

    auto root = new TestContainer;
    auto scaler = new Scaler;
    root.children.add(scaler);

    scaler.width = 50;
    scaler.height = 20;
    scaler.margin = Thickness(100, 50, 0, 0);
    scaler.horizontalAlignment = HorizontalAlignment.left;
    scaler.verticalAlignment = VerticalAlignment.top;

    root.measure(Size(400, 300));
    root.arrange(Rect(0, 0, 400, 300));
    assert(scaler.arrangedRect == Rect(100, 50, 50, 20));

    auto ctx = new RecordingContext;
    root.renderSubtree(ctx);

    // Scale first, then the element's own placement: (10,10) doubles to
    // (20,20) and then moves by (100,50).  Composed the other way it would be
    // (10+100, 10+50) doubled, which is (220, 120) -- not subtly wrong.
    assert(ctx.entries[$ - 1].rect == Rect(120, 70, 40, 40));
}

unittest
{
    // A margin and an alignment move a child, and its drawing code does not
    // notice.  Both halves matter: the first is that the placement is
    // honoured, the second is the promise of the whole design.
    auto parent = new TestContainer;
    auto child = new Marker;
    parent.children.add(child);

    child.width = 50;
    child.height = 20;
    child.margin = Thickness(5);
    child.horizontalAlignment = HorizontalAlignment.right;
    child.verticalAlignment = VerticalAlignment.bottom;

    parent.measure(Size(200, 100));
    parent.arrange(Rect(0, 0, 200, 100));
    assert(child.arrangedRect == Rect(145, 75, 50, 20));

    auto ctx = new RecordingContext;
    child.renderSubtree(ctx);
    assert(ctx.entries[0].rect == Rect(145, 75, 50, 20), "where the parent put it");

    // And what it asked to draw, in its own space, was the origin.
    assert(ctx.entries[0].transform.transform(Point(0, 0)) == Point(145, 75));
    assert(child.actualWidth == 50 && child.actualHeight == 20,
           "its own bounds are Rect(0, 0, 50, 20) and it never said otherwise");
}

unittest
{
    // The root is not a special case -- it pushes its own placement too,
    // which is why a Window needs no exception rather than being one.
    auto e = new Marker;
    e.arrange(Rect(10, 20, 300, 150));

    auto ctx = new RecordingContext;
    e.renderSubtree(ctx);

    assert(ctx.entries[0].rect == Rect(10, 20, 300, 150));
}

unittest
{
    // What an element sees when it asks where it is.
    static class Asker : Element
    {
        Point origin;

        protected override void onRender(DrawingContext context)
        {
            origin = context.currentTransform.transform(Point(0, 0));
        }
    }

    auto root = new TestContainer;
    auto asker = new Asker;
    root.children.add(asker);

    asker.width = 40;
    asker.height = 30;
    asker.horizontalAlignment = HorizontalAlignment.right;
    asker.verticalAlignment = VerticalAlignment.bottom;

    root.measure(Size(200, 100));
    root.arrange(Rect(0, 0, 200, 100));

    root.renderSubtree(new RecordingContext);
    assert(asker.origin == Point(160, 70), "the current transform maps my space to the window's");
}

unittest
{
    // An exception on its way out of an element unwinds every push it passes,
    // so whoever called renderSubtree finds the context as they left it.
    import std.exception : assertThrown;

    static class Thrower : Element
    {
        protected override void onRender(DrawingContext context)
        {
            throw new Exception("boom");
        }
    }

    auto root = new TestContainer;
    auto middle = new TestContainer;
    auto thrower = new Thrower;
    root.children.add(middle);
    middle.children.add(thrower);

    root.measure(Size(200, 100));
    root.arrange(Rect(0, 0, 200, 100));

    auto ctx = new RecordingContext;
    assertThrown(root.renderSubtree(ctx));
    assert(ctx.depth == 0, "three pushes, three pops, one exception");

    // The positive control: a walk that returns normally ends level too.
    auto plain = new RecordingContext;
    new Element().renderSubtree(plain);
    assert(plain.depth == 0);
}

unittest
{
    // renderBounds is the element's own box, in its own space.
    auto e = new Element;
    assert(e.renderBounds == Rect(0, 0, 0, 0), "nothing until it has been arranged");

    e.arrange(Rect(10, 20, 300, 150));
    assert(e.renderBounds == Rect(0, 0, 300, 150), "its size, at its own origin");
}

unittest
{
    // toRootSpace agrees with what the render walk actually does.
    //
    // Asserted against the recorder's own output rather than against numbers
    // written out here, so that the two cannot drift apart: this is the same
    // tree as the nesting test above, and the point is that the offset the
    // walk accumulates and the offset this computes are the same offset.
    auto root = new Marker;
    auto a = new Marker;
    auto g = new Marker;
    root.children.add(a);
    a.children.add(g);

    a.margin = Thickness(10);
    g.margin = Thickness(5);

    root.measure(Size(200, 100));
    root.arrange(Rect(0, 0, 200, 100));

    auto ctx = new RecordingContext;
    root.renderSubtree(ctx);

    assert(root.toRootSpace(root.renderBounds) == ctx.entries[0].rect);
    assert(a.toRootSpace(a.renderBounds) == ctx.entries[1].rect);
    assert(g.toRootSpace(g.renderBounds) == ctx.entries[2].rect);
}

unittest
{
    // A detached element is the top of its own fragment, so the walk covers
    // only its own placement.
    auto orphan = new Element;
    orphan.arrange(Rect(7, 9, 40, 30));

    assert(orphan.root is orphan);
    assert(orphan.toRootSpace(Rect(1, 2, 5, 5)) == Rect(8, 11, 5, 5));
}

unittest
{
    // A property that says it affects rendering gets a repaint asked for, and
    // nothing else: it is not a size and it is not a place.
    //
    // No property in the framework carries this flag today, and that is the
    // answer rather than an oversight -- everything visible that the sizing
    // and alignment properties change moves the element, and arranging asks
    // for the repaint itself under a check the flag would not have.  The flag
    // is wired for the first property that genuinely needs it: a Background,
    // a Foreground, an Opacity, the day brushes exist.
    static class Painted : Element
    {
        shared static this()
        {
            PropertyMetadata renderMeta;
            renderMeta.defaultValue = Value(0);
            renderMeta.affectsRender = true;

            shadeProperty = Property.register("shade", getRtti!int(), getRtti!Painted(), renderMeta);
        }

        static immutable(Property) shadeProperty;
    }

    auto parent = new TestContainer;
    auto e = new Painted;
    parent.children.add(e);

    parent.measure(Size(500, 400));
    parent.arrange(Rect(0, 0, 500, 400));
    e.invalidateVisual();
    parent.updateLayout();
    assert(e.isMeasureValid && e.isArrangeValid && e.isVisualValid);

    e.setValue(Painted.shadeProperty, Value(1));

    assert(!e.isVisualValid, "it said it would look different, and it is taken at its word");
    assert(e.isMeasureValid, "but it is the same size");
    assert(e.isArrangeValid, "and in the same place");
    assert(parent.isVisualValid, "and its parent did not change at all");
}

unittest
{
    // What an element says about the keyboard before anything has given it any.
    auto e = new Element;

    assert(!e.focusable, "structure does not take keys");
    assert(e.isTabStop, "but if it ever takes them, Tab stops on it");
    assert(!e.isFocused);
    assert(Element.isFocusedProperty.isReadOnly,
           "user code reports on the keyboard, never moves it");

    // Asking with nothing above to ask is refused rather than pretended.
    e.focusable = true;
    assert(!e.focus(), "an element in no window has nowhere to ask");
    assert(!e.isFocused);
}

unittest
{
    // The request travels to the root, and the root is the one that answers --
    // the same shape the capture uses, so that element.d never names a window.
    static class Surface : TestContainer
    {
        Element focused;
        Element released;

        override bool focusAsRoot(Element target)
        {
            if (target is null || !target.focusable)
                return false;

            if (focused !is null)
                focused.setFocused(false);

            focused = target;
            target.setFocused(true);
            return true;
        }

        override void clearFocusAsRoot(Element target)
        {
            if (focused !is target)
                return;

            released = target;
            focused.setFocused(false);
            focused = null;
        }
    }

    auto surface = new Surface;
    auto first = new Element;
    auto second = new Element;
    auto structure = new TestContainer;

    surface.children.add(structure);
    structure.children.add(first);
    structure.children.add(second);

    first.focusable = true;
    second.focusable = true;

    // From any depth: what answers is the root, not the parent.
    assert(first.focus());
    assert(first.isFocused && surface.focused is first);

    assert(second.focus());
    assert(second.isFocused);
    assert(!first.isFocused, "one element at a time, and the old one is told");

    // Nothing in between is marked -- that is the difference from IsMouseOver,
    // which is true all the way up.
    assert(!structure.isFocused && !surface.isFocused);

    // Something that cannot take the keyboard does not get it, and does not
    // take it away from whoever has it either.
    assert(!structure.focus());
    assert(second.isFocused, "a refused request changes nothing");

    second.unfocus();
    assert(!second.isFocused && surface.focused is null);
    assert(surface.released is second);

    // Giving up something already given up is not an error.
    second.unfocus();
    assert(surface.focused is null);
}

unittest
{
    // A change to an inherited value is heard all the way down the tree, and
    // acted on: an element whose value it is has its layout marked, and one
    // that has a value of its own is left alone.
    static class Words : Element
    {
        shared static this()
        {
            PropertyMetadata meta;
            meta.defaultValue = Value(10);
            meta.inherits = true;
            meta.affectsMeasure = true;
            sizeProperty = Property.registerAttached("size", getRtti!int(), getRtti!Words(), meta);
        }

        static immutable(Property) sizeProperty;

        string[] log;

        this()
        {
            onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                                  const(Value) oldValue, const(Value) newValue) {
                import std.conv : text;

                if (property is sizeProperty)
                    log ~= text(oldValue.get!int, " to ", newValue.get!int);
            };
        }

        protected override void onAttached(Element parent) { log ~= "in"; }
        protected override void onDetached(Element oldParent) { log ~= "out"; }
    }

    auto root = new TestContainer;
    auto panel = new TestContainer;
    auto near = new Words;
    auto own = new Words;
    own.setValue(Words.sizeProperty, Value(50));
    own.log = null;

    root.children.add(panel);
    panel.children.add(near);
    panel.children.add(own);
    assert(near.log == ["in"], "nothing came with the place");

    root.measure(Size(100, 100));
    root.arrange(Rect(0, 0, 100, 100));

    root.setValue(Words.sizeProperty, Value(20));
    assert(near.log == ["in", "10 to 20"]);
    assert(!near.isMeasureValid);
    assert(own.isMeasureValid && own.log == ["in"]);

    // Leaving takes the value away and coming brings it, before the hook that
    // says so.
    panel.detach();
    assert(near.log[2 .. $] == ["20 to 10"], "it went with the panel, which is what left");

    near.detach();
    assert(near.log[3 .. $] == ["out"]);

    root.children.add(near);
    assert(near.log[4 .. $] == ["10 to 20", "in"]);

    auto other = new TestContainer;
    other.setValue(Words.sizeProperty, Value(30));
    root.children.clear();
    other.children.add(near);
    assert(near.log[6 .. $] == ["20 to 10", "out", "10 to 30", "in"]);

    // Replacing one child with another is both at once.
    auto next = new Words;
    other.children[0] = next;
    assert(near.log[10 .. $] == ["30 to 10", "out"]);
    assert(next.log == ["10 to 30", "in"]);
}

unittest
{
    // A child taken out by somebody who heard of the change is not told that it
    // has come.
    static class Shy : Element
    {
        shared static this()
        {
            PropertyMetadata meta;
            meta.defaultValue = Value(0);
            meta.inherits = true;
            noiseProperty = Property.registerAttached("noise", getRtti!int(), getRtti!Shy(), meta);
        }

        static immutable(Property) noiseProperty;

        int came, went;

        protected override void onAttached(Element parent) { ++came; }
        protected override void onDetached(Element oldParent) { ++went; }
    }

    auto loud = new TestContainer;
    loud.setValue(Shy.noiseProperty, Value(11));

    auto shy = new Shy;
    shy.onPropertyChanged ~= (CherryObject sender, immutable(Property) property,
                              const(Value) oldValue, const(Value) newValue) {
        if (property is Shy.noiseProperty && newValue.get!int > 10)
            shy.detach();
    };

    loud.children.add(shy);
    assert(shy.parent is null && loud.children.length == 0);
    assert(shy.came == 0 && shy.went == 1);
}

unittest
{
    // Switching a panel off switches off everything in it, and each of them
    // hears it once.  What they were told themselves is not touched, so a
    // button switched off on its own stays off when the panel comes back.
    auto panel = new TestContainer;
    auto inner = new TestContainer;
    auto plain = new Element;
    auto off = new Element;

    panel.children.add(inner);
    inner.children.add(plain);
    inner.children.add(off);

    assert(plain.enabled && plain.isEnabled, "nobody has said otherwise");

    off.enabled = false;
    assert(!off.isEnabled && inner.isEnabled && plain.isEnabled, "itself and nobody else");

    Element[] heard;
    foreach (element; [cast(Element) panel, inner, plain, off])
        element.onPropertyChanged ~= (Element sender) {
            return (CherryObject obj, immutable(Property) property, const(Value) was, const(Value) now) {
                if (property is Element.isEnabledProperty)
                    heard ~= sender;
            };
        }(element);

    panel.enabled = false;

    assert(!inner.isEnabled && !plain.isEnabled);
    assert(inner.enabled && plain.enabled, "told nothing themselves");
    assert(heard == [cast(Element) panel, inner, plain], "from the top down, and only on a change");

    plain.enabled = true;
    assert(!plain.isEnabled, "saying so inside a disabled panel does not get it out");

    heard = null;
    panel.clearValue(Element.enabledProperty);

    assert(inner.isEnabled && plain.isEnabled && !off.isEnabled);
    assert(heard == [cast(Element) panel, inner, plain]);

    assert(Element.isEnabledProperty.isReadOnly, "an answer, not a switch");
}

unittest
{
    // It goes with the place.  Put into a disabled panel, a whole subtree is
    // disabled before it hears that it has been attached; taken out, it is
    // itself again.
    static class Witness : Element
    {
        bool attachedEnabled = true;
        bool detachedEnabled;

    protected:
        override void onAttached(Element parent) { attachedEnabled = isEnabled; }
        override void onDetached(Element parent) { detachedEnabled = isEnabled; }
    }

    auto off = new TestContainer;
    off.enabled = false;

    auto group = new TestContainer;
    auto leaf = new Element;
    group.children.add(leaf);

    off.children.add(group);
    assert(!group.isEnabled && !leaf.isEnabled);

    off.children.remove(group);
    assert(group.isEnabled && leaf.isEnabled);

    auto witness = new Witness;
    off.children.add(witness);
    assert(!witness.attachedEnabled);
    off.children.remove(witness);
    assert(witness.detachedEnabled);
}

unittest
{
    // A handler that switches the panel on again while the news of its being
    // off is still on the way down: everybody ends up with the truth.
    auto panel = new TestContainer;
    auto first = new Element;
    auto second = new Element;
    panel.children.add(first);
    panel.children.add(second);

    first.onPropertyChanged ~= (CherryObject obj, immutable(Property) property, const(Value) was, const(Value) now) {
        if (property is Element.isEnabledProperty && !first.isEnabled)
            panel.enabled = true;
    };

    panel.enabled = false;

    assert(panel.enabled);
    assert(panel.isEnabled && first.isEnabled && second.isEnabled);
}
