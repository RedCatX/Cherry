module cherry.ui.controls.radiobutton;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.buttonbase : ClickMode;
import cherry.ui.controls.togglebutton;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

/**
 * One of several of which one is chosen: turned on by a click, and off when another one is
 * turned on.
 *
 * **Those side by side belong together**, which is to say those with the same parent.
 * Where they are not all in one place, or where there are two sets of them in it, `group`
 * gives them a name, and then all of that name in the window belong together:
 * ---
 * StackPanel {
 *     RadioButton { content: "Small", checked: true }
 *     RadioButton { content: "Large" }
 * }
 * ---
 *
 * **Often there is one value behind all of them.**  Each shows whether it is the one, and a
 * click on it says that it is to be:
 * ---
 * RadioButton => small { content: "Small", checked: @{ settings.size == Size.small } }
 * RadioButton => large { content: "Large", checked: @{ settings.size == Size.large } }
 * ---
 * ---
 * small.onClick ~= (Element sender, RoutedEventArgs args) { settings.size = Size.small; };
 * ---
 *
 * Whoever is turned off by another one is so on behalf of the user: what follows a source by
 * `@` is left to it, and `@@` tells it.
 *
 * **For the keyboard they are one thing.**  Tab comes to the one that is on, or to the first,
 * and leaves all of them with the next press.  The arrows go from one to the next, round and
 * round, and choose as they go.
 *
 * It leaves Enter to the default button and is only as wide as what is in it, as a CheckBox.
 */
class RadioButton : ToggleButton
{
    shared static this()
    {
        PropertyMetadata groupMeta;
        groupMeta.defaultValue = Value("");
        groupMeta.onPropertyChanged ~= &groupChanged;

        groupProperty = Property.register("group",
            getRtti!string(), getRtti!RadioButton(), groupMeta);

        keepToTheLeft!RadioButton();
    }

    static immutable(Property) groupProperty;

   /**
    * The name of those it belongs to, or nothing for the ones beside it that have no name
    * either.
    *
    * Nobody keeps a list of them.  They are looked for when one is turned on, gets another
    * name or is put into its parent, and of two that are on the later one stays.  A panel
    * that comes into the window with one that is on in it does not count: both stay as they
    * are until the next choice.
    */
    @property string group() const
    {
        return getValue(groupProperty).get!string;
    }

    /// ditto
    @property void group(string value)
    {
        setValue(groupProperty, Value(value));
    }

    /// Left to the default button.
    override @property bool takesEnter() const
    {
        return false;
    }

    /// Those that belong together are one stop.
    override @property TabGroup tabGroup()
    {
        return group.length ? TabGroup(null, group) : TabGroup(parent);
    }

    /// The one that is on is the one Tab comes to.
    override @property bool isTabEntry() const
    {
        return checked;
    }

protected:
    override void toggle()
    {
        offerValue(checkedProperty, Value(true));
    }

    override void toggled()
    {
        turnOffOthers();
        super.toggled();
    }

    override void onAttached(Element parent)
    {
        super.onAttached(parent);
        turnOffOthers();
    }

    override void handleKeyDown(RoutedEventArgs args)
    {
        super.handleKeyDown(args);

        // What is typed into something inside of it comes past here as well.
        auto pressed = cast(KeyEventArgs) args;
        if (pressed is null || args.handled || args.originalSource !is this
            || pressed.modifiers != ModifierKeys.none || clickMode == ClickMode.hover)
        {
            return;
        }

        switch (pressed.key)
        {
            case Key.down, Key.right: args.handled = chooseNext(1);  break;
            case Key.up, Key.left:    args.handled = chooseNext(-1); break;
            default:                                                 break;
        }
    }

private:
   /*
    * Goes on to the next one that takes the keyboard, or back, and clicks it.  False if there
    * is no other, and then the key is for whatever they are in.
    */
    bool chooseNext(int step)
    {
        auto all = together;
        immutable count = cast(ptrdiff_t) all.length;

        ptrdiff_t from;
        while (all[from] !is this)
            ++from;

        foreach (i; 1 .. count)
        {
            auto next = all[(from + step * i + count) % count];

            if (next.focus())
            {
                next.click();
                return true;
            }
        }

        return false;
    }

    /// All that belong together, this one among them, in the order they have in the tree.
    RadioButton[] together()
    {
        RadioButton[] found;
        immutable name = group;

        void take(Element element)
        {
            auto button = cast(RadioButton) element;
            if (button !is null && button.group == name)
                found ~= button;
        }

        void takeAll(Element top)
        {
            take(top);
            foreach (child; top.below)
                takeAll(child);
        }

        if (name.length)
            takeAll(root);
        else if (parent is null)
            take(this);
        else
            foreach (child; parent.logicalChildren)
                take(child);

        return found;
    }

    /// Does nothing unless this one is on.
    void turnOffOthers()
    {
        if (!checked)
            return;

        foreach (other; together)
        {
            if (other !is this && other.checked)
                other.offerValue(checkedProperty, Value(false));

            // Somebody who heard of it has chosen another one, and that is the later one.
            if (!checked)
                return;
        }
    }

    static void groupChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto button = cast(RadioButton) cast() obj)
            button.turnOffOthers();
    }
}
