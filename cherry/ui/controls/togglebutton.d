module cherry.ui.controls.togglebutton;

/*
 * A module constructor here is safe for the reason stackpanel.d's banner spells
 * out: the imports of this package run one way.
 */

import cherry.core.multicast : event;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.value;
import cherry.ui.controls.buttonbase;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;

/**
 * A button that stays on when it is clicked, and goes off with the next click: bold
 * and italic in a tool bar, or the arrow that opens a list.
 *
 * It is also what everything else that is on or off is made from.
 *
 * **It never argues with a binding.**  A click changes `checked` where that is free to
 * change, and with `@@` it changes the source.  Where `checked` only shows something,
 * by `@` or an expression, the click leaves it alone, and the program does in onClick
 * whatever the click is for:
 * ---
 * ToggleButton { content: "Bold", checked: @@format.bold }
 * ToggleButton => play { content: "Play", checked: @player.isPlaying }
 * ---
 * ---
 * play.onClick ~= (Element sender, RoutedEventArgs args) { player.playOrPause(); };
 * ---
 */
class ToggleButton : ButtonBase
{
    shared static this()
    {
        PropertyMetadata checkedMeta;
        checkedMeta.defaultValue = Value(false);
        checkedMeta.onPropertyChanged ~= &checkedChanged;

        checkedProperty = Property.register("checked",
            getRtti!bool(), getRtti!ToggleButton(), checkedMeta);

        toggleEvent = RoutedEvent.register("onToggle", RoutingStrategy.bubble,
            getRtti!ToggleButton());
    }

    static immutable(Property) checkedProperty;
    static immutable(RoutedEvent) toggleEvent;

    /// Whether it is on.
    @property bool checked() const
    {
        return getValue(checkedProperty).get!bool;
    }

    /// ditto
    @property void checked(bool value)
    {
        setValue(checkedProperty, Value(value));
    }

   /**
    * Raised when it has gone on or off, whoever has done that: the user, a binding or the
    * program.  What is only for the user's clicks belongs in onClick, which comes after
    * this one and finds `checked` as the click has left it.
    *
    * Bubbling, so a window can listen once for all there are in it, and args.source is
    * the one that has changed.
    */
    @event @property auto onToggle()
    {
        return routedAccessor(this, toggleEvent);
    }

protected:
    override void click()
    {
        toggle();
        super.click();
    }

   /**
    * What a click changes, before anybody hears of it.  One that does not simply go on and
    * off overrides this, and gives its values with offerValue.
    */
    void toggle()
    {
        offerValue(checkedProperty, Value(!checked));
    }

   /**
    * Called when it has gone on or off, and raises onToggle.  What else belongs to the change
    * goes into an override, before the call of this one if whoever listens is to find it
    * done.
    */
    void toggled()
    {
        raiseEvent(new RoutedEventArgs(toggleEvent));
    }

    override void handleKeyDown(RoutedEventArgs args)
    {
        // Held down, Enter clicks a button over and over.  This one would only flicker, and
        // end up on or off by chance.
        auto pressed = cast(KeyEventArgs) args;
        if (pressed !is null && pressed.key == Key.enter && pressed.isRepeat
            && takesEnter && args.originalSource is this)
        {
            args.handled = true;
            return;
        }

        super.handleKeyDown(args);
    }

private:
    static void checkedChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        if (auto button = cast(ToggleButton) cast() obj)
            button.toggled();
    }
}

/*
 * The defaults of those with words beside something to click on: the words begin at the
 * left, level with it, and the whole is no wider than it has to be.
 */
package void keepToTheLeft(T : ToggleButton)()
{
    PropertyMetadata placeMeta;
    placeMeta.defaultValue = Value(HorizontalAlignment.left);
    T.horizontalAlignmentProperty.overrideMetadata(getRtti!T(), placeMeta);

    PropertyMetadata acrossMeta;
    acrossMeta.defaultValue = Value(HorizontalAlignment.left);
    T.horizontalContentAlignmentProperty.overrideMetadata(getRtti!T(), acrossMeta);

    PropertyMetadata downMeta;
    downMeta.defaultValue = Value(VerticalAlignment.top);
    T.verticalContentAlignmentProperty.overrideMetadata(getRtti!T(), downMeta);
}
