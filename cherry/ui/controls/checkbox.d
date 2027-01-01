module cherry.ui.controls.checkbox;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.togglebutton;
import cherry.ui.media.brush : Brush;
import cherry.ui.palette : like;

/**
 * A box to tick, with words beside it that say what for.
 *
 * The words are its content, and a click on them is a click on the box:
 * ---
 * CheckBox { content: "Look for updates", checked: @@settings.checkUpdates }
 * ---
 *
 * **One box may stand for many.**  `mixed` is for when some of them are on and some are
 * not.  That is something to be shown and nothing to be chosen, so the program says it,
 * and a click asks for all of them:
 * ---
 * CheckBox => all {
 *     content: "All files",
 *     checked: @{ list.chosen == list.count },
 *     mixed: @{ list.chosen > 0 && list.chosen < list.count }
 * }
 * ---
 * ---
 * all.onClick ~= (Element sender, RoutedEventArgs args) { list.chooseAll(!all.checked); };
 * ---
 *
 * **Enter is not for it**, here as elsewhere in Windows: that presses the default button
 * of the window, and Space ticks the box.
 *
 * It is only as wide as what is in it, so that a click far to the right of the words
 * changes nothing.
 */
class CheckBox : ToggleButton
{
    /// The box while it is off, and the circle of a RadioButton, which goes by the same.
    /// On, they have the colours of what stands out.
    static struct Colors
    {
        @like("buttonBackground")         Brush background;
        @like("buttonBackgroundHot")      Brush backgroundHot;
        @like("accentPressed")            Brush backgroundPressed;
        @like("buttonBackgroundDisabled") Brush backgroundDisabled;

        @like("buttonBorder")             Brush border;
        @like("buttonBorderHot")          Brush borderHot;
        @like("accentPressed")            Brush borderPressed;
        @like("buttonBorderDisabled")     Brush borderDisabled;
    }

    shared static this()
    {
        PropertyMetadata mixedMeta;
        mixedMeta.defaultValue = Value(false);
        mixedMeta.onPropertyChanged ~= &mixedChanged;

        mixedProperty = Property.register("mixed",
            getRtti!bool(), getRtti!CheckBox(), mixedMeta);

        keepToTheLeft!CheckBox();
    }

    static immutable(Property) mixedProperty;

   /**
    * Whether it stands for several things of which some are on and some are not.
    *
    * It is what is seen then, whatever `checked` is, and the two do not change each other.
    * Only a click sees to both: it takes this away and turns the box on.  onToggle tells of
    * either, and of such a click once.
    */
    @property bool mixed() const
    {
        return getValue(mixedProperty).get!bool;
    }

    /// ditto
    @property void mixed(bool value)
    {
        setValue(mixedProperty, Value(value));
    }

    /// Left to the default button.
    override @property bool takesEnter() const
    {
        return false;
    }

protected:
    override void toggle()
    {
        if (!mixed)
        {
            super.toggle();
            return;
        }

        // Nobody is told between the two, where it would be neither what it was nor what it
        // is going to be.
        _isChanging = true;
        _hasChanged = false;

        {
            scope (exit) _isChanging = false;
            offerValue(mixedProperty, Value(false));
            offerValue(checkedProperty, Value(true));
        }

        if (_hasChanged)
            toggled();
    }

    override void toggled()
    {
        if (_isChanging)
            _hasChanged = true;
        else
            super.toggled();
    }

private:
    static void mixedChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto box = cast(CheckBox) cast() obj)
            box.toggled();
    }

    // Whether a click is at work on both, and whether that came to anything so far.
    bool _isChanging;
    bool _hasChanged;
}
