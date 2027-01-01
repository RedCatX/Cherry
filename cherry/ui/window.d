module cherry.ui.window;

/*
 * The one module of cherry.ui outside the controls package that imports a
 * control, because a Window is one.
 *
 * This module has a module constructor and so has control.d, which it reaches
 * through content.d.  That is safe for as long as neither of the two reaches
 * back here: see the banner in content.d.  Everything below -- element.d,
 * layout.d, event.d, input.d, visual.d -- goes on importing no control at all.
 */

import cherry.ui.application : UIApplication;
import cherry.core.multicast;
import cherry.core.obj : ValueOrigin;
import cherry.core.property;
import cherry.core.rtti;
import cherry.core.threading : DispatcherPriority;
import cherry.core.value;
import cherry.platform;
import cherry.ui.controls.content : ContentControl;
import cherry.ui.element;
import cherry.ui.event;
import cherry.ui.input;
import cherry.ui.layout : LayoutManager;
import cherry.ui.palette : Palette;
import cherry.ui.theme : Theme;
import cherry.ui.visual : Visual;


/**
 * A delegate type for handling a window that is about to close.
 *
 * The decision travels as a ref parameter rather than a return value: a
 * Multicast hands back only the last handler's result, so a returned bool
 * would quietly discard every subscriber but one.  With a ref, any of them
 * can object, and each sees whether an earlier one already did.
 */
alias WindowClosingHandler = void delegate(Window window, ref bool cancel);

/**
 * A top-level window: the root of an element tree bound to a native window
 * surface.
 *
 * Title, width and height are dependency properties; changing them pushes
 * the new values to the platform, and platform-driven changes (the user
 * resizing the window) flow back into the properties without echoing.
 * Native input arrives through a private PlatformWindowHost adapter, is
 * hit-tested against the tree, and is raised as a routed event on the deepest
 * element under the pointer -- so the platform plumbing does not leak into the
 * window's public API, and a handler on an ancestor still hears it on the way
 * up.
 *
 * **It shows one element, its content**, and gives it the whole client area,
 * less the border and the padding when there are any.  A window with several
 * things in it has a panel for its content, which is what decides who goes
 * where.
 *
 * **It has the theme of all windows**, Theme.current, and changes along with that,
 * unless it is given one of its own.
 */
class Window : ContentControl
{
    shared static this()
    {
        PropertyMetadata titleMeta;
        titleMeta.defaultValue = Value("Window");
        titleMeta.onPropertyChanged ~= &titleChanged;
        titleProperty = Property.register("title", getRtti!string(), getRtti!Window(), titleMeta);

        // Width and Height belong to Element -- every element has a size, and
        // a window is not the exception.  What differs is what the size means
        // here: unset is no answer for something the OS must be handed a
        // number for, and a change has to reach the native window.  Both of
        // those are metadata, not grounds for a second pair of properties.
        PropertyMetadata widthMeta;
        widthMeta.defaultValue = Value(600.0f);
        widthMeta.onPropertyChanged ~= &sizeChanged;
        widthProperty.overrideMetadata(getRtti!Window(), widthMeta);

        PropertyMetadata heightMeta;
        heightMeta.defaultValue = Value(400.0f);
        heightMeta.onPropertyChanged ~= &sizeChanged;
        heightProperty.overrideMetadata(getRtti!Window(), heightMeta);

        // A control takes the keyboard when it is clicked, and a window is a
        // control -- but it is what gives the keyboard out.  Left at Control's
        // answer, a click on the empty part of a window would take the keyboard
        // away from the field being typed into.  With nothing focused the keys
        // come to the window anyway; see keyTarget.
        PropertyMetadata focusableMeta;
        focusableMeta.defaultValue = Value(false);
        focusableProperty.overrideMetadata(getRtti!Window(), focusableMeta);

        // The title bar goes with the rest.
        PropertyMetadata paletteMeta;
        paletteMeta.onPropertyChanged ~= &paletteChanged;
        paletteProperty.overrideMetadata(getRtti!Window(), paletteMeta);
    }

    static immutable(Property) titleProperty;

    @property string title() const
    {
        return getValue(titleProperty).get!string;
    }

    @property void title(string value)
    {
        setValue(titleProperty, Value(value));
    }

	/**
    * Raised when the window is about to close, whether the request came from
    * the user or from close().  Setting cancel keeps the window open; pair
    * that with hide() to make the close button put the window away instead.
    *
    * Shutting the application down does not raise this: by then the decision
    * has been made elsewhere, and a window is not entitled to veto it.
    */
    @event @property auto onClosing()
    {
        return eventAccessor(&_onClosing);
    }

   /**
    * Raised after the native window has been destroyed.  A plain Multicast
    * event: window lifetime is not a tree concern, so it does not route.
    * Declared through the @event accessor pattern: subscription-only from
    * the outside, raised only by the window itself.
    */
    @event @property auto onClosed()
    {
        return eventAccessor(&_onClosed);
    }

   /**
    * Creates a window backed by the platform's native implementation.
    */
    this()
    {
        this((PlatformWindowHost host) => createPlatformWindow(host));
    }

   /**
    * Creates a window backed by the factory's PlatformWindow -- the seam
    * used by tests to substitute a fake platform.
    */
    this(scope PlatformWindow delegate(PlatformWindowHost) platformFactory)
    in {
        assert(platformFactory !is null);
    }
    do {
        /*auto app = UIApplication.instance;
        if (app is null)
            throw new Exception("Window requires a UIApplication instance.");*/

        _platform = platformFactory(new PlatformHost);

        // Push the effective (default or preset) values to the platform.
        _platform.setTitle(getValue(titleProperty).get!string);
        _platform.setClientSize(cast(int) width, cast(int) height);

        settleWindowTheme();
        Theme.follow(&settleWindowTheme);
        LayoutManager.forCurrentThread().addSurface(this);

        // Lay the tree out once here, so an element added to a brand new
        // window can be asked for its actualWidth without first waiting for
        // whatever resize the platform happens to report.
        performLayout();

        // Register new Window object in UIApplication
        if (UIApplication.instance !is null)
		{
            UIApplication.instance.registerWindow(this);
            _registered = true;
        }
    }

   /**
    * Makes the window visible.
    */
    void show()
    {
        verifyAlive();
        _platform.show();
    }

   /**
    * Takes the window off the screen without destroying it.
    *
    * This is the reversible counterpart of close(): the native window, its
    * renderer and its place in the application's window list all survive, so
    * show() brings it back where it was.  An application that wants its
    * close button to tuck the window away rather than end it cancels
    * onClosing and calls this.
    */
    void hide()
    {
        verifyAlive();
        _platform.hide();
    }

   /**
    * Schedules a repaint of the whole window content.
    *
    * Silent on a window that has been closed, rather than throwing the way
    * show() and hide() do.  Those are asked to do something; this one is told
    * something needs redrawing, and on a window that is gone the honest
    * answer is that there is nothing to do -- not that the caller erred.  A
    * handler running from onClosed has every right to touch the tree.
    */
    void invalidate()
    {
        if (_destroyed)
            return;

        _platform.invalidate();
    }

   /**
    * Asks the window to close, raising onClosing first: a handler that sets
    * cancel keeps the window alive, exactly as it does when the request came
    * from the window's own close button.
    *
    * Closing destroys the native window -- it is not the reverse of show().
    * Closing an already closed window does nothing.
    */
    void close()
    {
        if (_destroyed)
            return;

        bool cancel;
        _onClosing(this, cancel);

        if (!cancel)
            forceClose();
    }

package(cherry):
   /**
    * Destroys the window without asking, for the application shutting down.
    */
    void forceClose()
    {
        if (_destroyed)
            return;

        _platform.close();
    }

   /**
    * Called when the application gains or loses the foreground.
    *
    * A plain delegate rather than an event: there is one application, and it
    * is the only thing entitled to hear this.  It is wired on a single
    * window -- the main one -- because the platform tells every top-level
    * window and the application wants to hear it once.
    */
    void delegate(bool active) activatedCallback;

   /**
    * Called when the session is ending; returning false asks to stop it.
    *
    * Wired on a single window for the same reason, and safely so: a window
    * without the callback agrees, and one refusal anywhere is enough to stop
    * the session.
    */
    bool delegate(SessionEndReason reason) sessionEndingCallback;

public:
   /**
    * The native window surface backing this window.
    */
    @property PlatformWindow platformWindow() pure nothrow @nogc
    {
        return _platform;
    }

private:
   /*
    * Adapter receiving the platform driver's notifications.  A nested class
    * so the host methods stay out of Window's public API and cannot collide
    * with user-facing names (e.g. the onMouseDown accessor).
    *
    * What it forwards to is named platformXxx for the other half of the same
    * reason: handleMouseMove and its siblings belong to Element, where they
    * mean "the event reached me" and a control overrides them.  These mean
    * "the platform said so", which is a different thing at a different layer --
    * and in D a name reused in a derived class hides the base's, so keeping
    * both would have quietly put the hooks out of reach of every window.
    */
    final class PlatformHost : PlatformWindowHost
    {
        void onCloseRequested()
        {
            // Default policy: closing is allowed.  A cancellable Closing
            // event can hook in here later.
            this.outer.close();
        }

        void onDestroyed()
        {
            this.outer.platformDestroyed();
        }

        void onResized(int width, int height)
        {
            this.outer.platformResized(width, height);
        }

        void onPaintRequested(Region region)
        {
            this.outer.platformPaintRequested(region);
        }

        void onActivationChanged(bool active)
        {
            if (this.outer.activatedCallback !is null)
                this.outer.activatedCallback(active);
        }

        bool onSessionEnding(SessionEndReason reason)
        {
            // Nobody listening on this window means nobody objects through
            // it; another window may still refuse.
            if (this.outer.sessionEndingCallback is null)
                return true;

            return this.outer.sessionEndingCallback(reason);
        }

        void onMouseDown(MouseButton button, int x, int y)
        {
            s_keyboardLast = false;
            this.outer.raiseMouseEvent(mouseDownEvent, button, x, y);
        }

        void onMouseUp(MouseButton button, int x, int y)
        {
            this.outer.raiseMouseEvent(mouseUpEvent, button, x, y);
        }

        void onMouseMove(int x, int y)
        {
            this.outer.platformMouseMove(x, y);
        }

        void onMouseWheel(float right, float down, ModifierKeys modifiers, int x, int y)
        {
            if (auto target = this.outer.mouseTarget(x, y))
                target.raiseEvent(new MouseWheelEventArgs(mouseWheelEvent, right, down, modifiers, x, y));
        }

        void onMouseLeave()
        {
            this.outer.platformMouseLeave();
        }

        void onMouseCaptureLost()
        {
            this.outer.platformMouseCaptureLost();
        }

        bool onKeyDown(Key key, ModifierKeys modifiers, bool isRepeat)
        {
            s_keyboardLast = true;
            return this.outer.platformKeyDown(key, modifiers, isRepeat);
        }

        bool onKeyUp(Key key, ModifierKeys modifiers)
        {
            return this.outer.platformKeyUp(key, modifiers);
        }

        void onTextInput(string text)
        {
            this.outer.platformTextInput(text);
        }

        void onFocusChanged(bool focused)
        {
            this.outer.platformFocusChanged(focused);
        }

        void onSystemColorsChanged()
        {
            Theme.systemMayHaveChanged();
        }
    }

   /**
    * Gives the keyboard to an element of this window's tree.
    *
    * One element at a time, which is what makes the focus a field rather than a
    * set: there is one keyboard.  The element that had it is told first and the
    * new one second, so a handler on either finds the state already settled --
    * the same ordering the hover chains use.
    *
    * Refused for an element that is not focusable, not enabled or not on the
    * screen, and for one that is not in this window: focus is a window's to
    * give, and an element that has left the tree has left the window that would
    * have given it.
    */
    public override bool focusAsRoot(Element target)
    {
        if (!giveFocus(target, s_keyboardLast))
            return false;

        // It may be out of sight, and nobody looked for it there: not with the mouse,
        // which goes only to what is seen and leaves it where it is.
        if (s_keyboardLast && currentFocus is target)
            target.bringIntoView();

        return true;
    }

    /// The same, and whether it is to be seen on the element that it has it.
    bool giveFocus(Element target, bool visible)
    {
        if (!mayFocus(target))
            return false;

        if (currentFocus is target)
        {
            // Tab may come round to the one place there is, which got the
            // keyboard by a click.
            if (visible)
                target.setFocused(true, true);

            return true;
        }

        dropFocus();

        // Whoever lost it may have used the moment.  A field that checks itself
        // on the way out can have disabled the very button that was clicked, or
        // asked for the keyboard back.
        if (_focused !is null || !mayFocus(target))
        {
            settleDefaulted();
            return currentFocus is target;
        }

        _focused = target;
        target.setFocused(true, visible);
        settleDefaulted();
        target.raiseEvent(new RoutedEventArgs(gotFocusEvent));

        return true;
    }

   /**
    * Takes it back, but only from the element that has it.
    *
    * Same guard as releasing a capture, and for the same reason: an element
    * giving up something it never had would otherwise pull the keyboard out
    * from under whoever really has it.
    */
    public override void clearFocusAsRoot(Element target)
    {
        if (target is null || currentFocus !is target)
            return;

        dropFocus();
        settleDefaulted();
    }

   /**
    * Something in this window has been enabled or disabled, shown or hidden, and
    * the whole tree already knows.  Whoever may no longer have the pointer gives
    * it up, then the keyboard, and hovering moves to where it belongs now --
    * without waiting for the mouse, which may not move again for a while.
    *
    * The keyboard is left nowhere rather than passed on, as it is by unfocus.
    *
    * Whose the next Enter is takes a walk over the whole tree to find out, so it
    * is looked for only when the change can have a part in it.  A list that
    * hides a thousand rows one by one is spared a thousand such walks.
    */
    public override void settleInputAsRoot(Element changed)
    {
        if (_destroyed)
            return;

        if (_mouseCaptor !is null && !mayHaveInput(_mouseCaptor))
            releaseCaptureAsRoot(_mouseCaptor);

        bool enterMoved = changed is _focused || changed is _defaulted;

        if (_focused !is null && !mayHaveInput(_focused))
        {
            dropFocus();
            enterMoved = true;
        }

        settleMouseOver();

        if (enterMoved || (_defaulted !is null && !isReachable(_defaulted))
            || findAction(changed, true) !is null)
        {
            settleDefaulted();
        }
    }

   /**
    * Something has come into this window.  It takes nothing from anybody, but
    * there may be a default button in it.
    */
    public override void attachedAsRoot(Element child)
    {
        if (findAction(child, true) !is null)
            settleDefaulted();
    }

   /**
    * Something has left this window.  Whoever had the pointer or the keyboard
    * may have left with it, and has to be told: a button that is gone would
    * never see the release, and the window would go on sending it the mouse.
    *
    * Asked from this side it is cheap.  They are known, along with the one that
    * Enter was for, and where each of them is now takes a walk up from it,
    * however much has left.
    */
    public override void detachedAsRoot(Element child)
    {
        bool hasLeft(Element element)
        {
            return element !is null && !holds(element);
        }

        if (hasLeft(_mouseCaptor) || hasLeft(_focused) || hasLeft(_defaulted))
            settleInputAsRoot(child);
    }

    /// Whether the element has a place in this window.
    bool holds(Element element)
    {
        for (auto e = element; e !is null; e = e.above)
        {
            if (e is this)
                return true;
            if (!e.isPlaced)
                return false;
        }

        return false;
    }

   /**
    * The element the typing goes to, or null.
    *
    * Checked rather than merely remembered: an element that is on its way out of
    * the tree is no longer in this window, and the window hears of it only when
    * it is out.
    */
    @property Element focusedElement()
    {
        return currentFocus;
    }

   /*
    * The platform took the pointer back, so whoever was holding it is told and
    * forgotten.  Nothing is asked of the platform here: it has already done it.
    */
    void platformMouseCaptureLost()
    {
        endCapture();
    }

   /*
    * The focused element, or null -- including when the one being remembered
    * has since left the tree.
    *
    * It usually hears of that from detachedAsRoot.  This is for whoever asks
    * before then, from a handler that runs while things are being taken apart.
    */
    @property Element currentFocus()
    {
        if (_focused !is null && _focused.root !is this)
            dropFocus();

        return _focused;
    }

   /*
    * Takes the keyboard off whoever has it, telling them, and leaves it
    * nowhere.
    *
    * Forgets first and tells second -- the same order endCapture uses, and for
    * the same reason: a handler that asks for the focus back from inside its
    * own LostFocus is then asking for something nobody holds, rather than
    * fighting a field that still names it.
    */
    void dropFocus()
    {
        auto was = _focused;
        _focused = null;

        if (was is null)
            return;

        was.setFocused(false);
        was.raiseEvent(new RoutedEventArgs(lostFocusEvent));
    }

   /*
    * A key, on its way to whoever has the keyboard.
    *
    * The focused element is to the keyboard what the hit element is to the
    * mouse, and with nothing focused the window itself is the target -- so a
    * shortcut handler on the window hears every key whether or not anything
    * inside has the focus.
    *
    * The answer travels back to the platform: what nothing handled is left for
    * Windows, which is what keeps Alt+F4 and F10 working.
    */
    bool platformKeyDown(Key key, ModifierKeys modifiers, bool isRepeat)
    {
        return raiseKeyEvent(new KeyEventArgs(keyDownEvent, key, modifiers, isRepeat));
    }

    /// ditto
    bool platformKeyUp(Key key, ModifierKeys modifiers)
    {
        return raiseKeyEvent(new KeyEventArgs(keyUpEvent, key, modifiers));
    }

    /// ditto
    void platformTextInput(string text)
    {
        raiseKeyEvent(new TextInputEventArgs(textInputEvent, text));
    }

    /// ditto
    bool raiseKeyEvent(RoutedEventArgs args)
    {
        auto target = keyTarget;
        if (target is null)
            return false;

        target.raiseEvent(args);
        return args.handled;
    }

   /*
    * The window stopped being the one the typing goes to, or started again.
    *
    * The focused element is put aside rather than forgotten, and given the
    * keyboard back when the window has it again -- which is what makes coming
    * back from another application land where the user left off.  While the
    * window is away nothing in it is focused, so nothing in it draws itself as
    * focused: a focus ring glowing in a background window is a lie about where
    * the next keystroke will go.
    */
    void platformFocusChanged(bool focused)
    {
        _hasKeyboard = focused;

        if (!focused)
        {
            _focusOnReturn = currentFocus;
            _visibleOnReturn = _focusOnReturn !is null && _focusOnReturn.isFocusVisible;
            dropFocus();
        }
        else if (_focusOnReturn !is null)
        {
            auto returning = _focusOnReturn;
            _focusOnReturn = null;
            giveFocus(returning, _visibleOnReturn);
        }

        settleDefaulted();
    }

   /*
    * Brings isDefaulted in line with where an Enter would go now.
    *
    * The one before is told first, as with the focus.  A handler of its change
    * may move things on, and then the news for the one after is old.
    */
    void settleDefaulted()
    {
        auto target = enterTarget();
        if (target is _defaulted)
            return;

        auto was = _defaulted;
        _defaulted = target;

        if (was !is null)
            was.setDefaulted(false);
        if (target !is null && _defaulted is target)
            target.setDefaulted(true);
    }

    /// Who would act on an Enter pressed now, or null.  What handleKeyDown does,
    /// told in advance.
    Element enterTarget()
    {
        if (_destroyed || !_hasKeyboard || !isEnabled)
            return null;

        auto focus = currentFocus;
        if (focus !is null && focus.takesEnter)
            return focus;

        return findAction(this, true);
    }

   /*
    * Who a key event is for: whoever has the keyboard, or this window.
    *
    * The window rather than nothing, so that an application with no focusable
    * element at all still gets its keys, at the one place that is certain to be
    * there.  Null only when the window itself is disabled: then nobody in it
    * hears the keys, and Windows still does what it does with Alt+F4.
    */
    Element keyTarget()
    {
        auto focus = currentFocus;
        if (focus !is null)
            return focus;

        return isEnabled ? this : null;
    }

    /// Whether the element could be given the keyboard at this moment.
    bool mayFocus(Element target)
    {
        return !_destroyed && target !is null && target.focusable && mayHaveInput(target);
    }

   /*
    * Whether the element may hold the pointer or the keyboard: it is in this
    * window, enabled, and on the screen -- itself and everything it is in.
    *
    * isHitTestVisible is left out on purpose.  Something being dragged turns it
    * off to see what it is over, and holds the pointer all the while.
    */
    bool mayHaveInput(Element element)
    {
        if (!element.isEnabled || element.root !is this)
            return false;

        for (auto e = element; e !is null; e = e.above)
            if (!e.visible || !(e.opacity > 0) || !e.isPlaced)
                return false;

        return true;
    }

protected:
   /**
    * Tab and Shift+Tab walk the focus, and the window is where they land.
    *
    * Here rather than on each control because the walk is over the whole tree
    * and no control can see one: a key bubbles from the focused element up, so
    * anything that did not claim Tab leaves it to arrive here.  A control that
    * wants Tab for itself -- a grid moving between cells, an editor inserting
    * one -- claims it on the way and this never sees it.
    */
    override void handleKeyDown(RoutedEventArgs args)
    {
        super.handleKeyDown(args);

        auto pressed = cast(KeyEventArgs) args;
        if (pressed is null)
            return;

        if (pressed.key == Key.tab)
        {
            if (moveFocus((pressed.modifiers & ModifierKeys.shift) != 0))
                args.handled = true;

            return;
        }

        // An Enter or an Escape that reached the window is one nothing wanted,
        // which is exactly when the default and cancel buttons get their turn.
        if (pressed.key == Key.enter || pressed.key == Key.escape)
        {
            if (dispatchToAction(pressed))
                args.handled = true;
        }
    }

private:
   /*
    * Moves the keyboard to the next or previous place it can go, wrapping at
    * the ends.
    *
    * Document order, which is the order the elements were put into the tree --
    * what a reader sees walking the markup, and what everyone expects Tab to
    * follow.  WPF's TabIndex, which lets that order be overridden, is not here;
    * neither are its navigation modes, which decide where a walk is allowed to
    * leave a container.  Both need the walk to exist first.
    *
    * With nothing focused, Tab starts at the first stop and Shift+Tab at the
    * last, so the first press always lands somewhere sensible.
    */
    bool moveFocus(bool backwards)
    {
        auto current = currentFocus;

        Element[] stops;
        collectTabStops(this, stops);
        stops = onePerGroup(stops, current);

        if (stops.length == 0)
            return false;

        ptrdiff_t index = -1;
        foreach (i, stop; stops)
        {
            if (stop is current)
            {
                index = i;
                break;
            }
        }

        immutable count = cast(ptrdiff_t) stops.length;

        ptrdiff_t next;
        if (index < 0)
            next = backwards ? count - 1 : 0;
        else
            next = (index + (backwards ? -1 : 1) + count) % count;

        return stops[next].focus();
    }

   /*
    * Hands an unclaimed Enter or Escape to the button that was waiting for it.
    *
    * The key is raised again, on the element that answered yes -- which is how
    * WPF's AccessKeyManager does the same job, and it means no new vocabulary:
    * the button already knows what Enter means and needs telling nothing else.
    *
    * The flag is not optional.  The second event bubbles up to this window like
    * any other, and an element that answered yes but then did nothing with the
    * key would send it round again for as long as the stack held out.
    */
    bool dispatchToAction(KeyEventArgs pressed)
    {
        if (_dispatchingAction)
            return false;

        immutable wantsDefault = pressed.key == Key.enter;

        auto target = findAction(this, wantsDefault);

        // Nothing to send it to, or it is the element that just declined it --
        // asking twice would get the same answer.
        if (target is null || target is keyTarget)
            return false;

        _dispatchingAction = true;
        scope (exit) _dispatchingAction = false;

        auto again = new KeyEventArgs(keyDownEvent, pressed.key,
                                      pressed.modifiers, pressed.isRepeat);
        target.raiseEvent(again);

        return again.handled;
    }

   /*
    * The first element that wants the key, in document order: the one given or
    * something in it.
    *
    * One per window: there are no focus scopes, so a dialog with two panels
    * each holding their own default button is not something this can express.
    *
    * Like the tab walk it leaves out what the keyboard passes by, so a default
    * button that is disabled or hidden leaves the key to the next one.  Unlike
    * it, this asks that last and only about those that want the key.  They are
    * one or two in a window, and the walk is made every time the focus moves:
    * asking everything else on the way would take several times as long.
    */
    Element findAction(Element top, bool wantsDefault)
    {
        if ((wantsDefault ? top.isDefaultAction : top.isCancelAction) && isReachable(top))
            return top;

        foreach (child; top.below)
            if (auto found = findAction(child, wantsDefault))
                return found;

        return null;
    }

    /// Whether the keyboard passes by neither the element nor anything it is in.
    static bool isReachable(Element element)
    {
        for (auto e = element; e !is null; e = e.above)
            if (!takesKeys(e))
                return false;

        return true;
    }

   /*
    * Every element the walk may stop on, in document order.
    *
    * Written as its own walk rather than a filter over `descendants` because it
    * has to **prune**: an element the keyboard passes by takes its children
    * with it, and a flat filter would keep offering them.
    */
    static void collectTabStops(Element parent, ref Element[] stops)
    {
        foreach (child; parent.below)
        {
            if (!takesKeys(child))
                continue;

            if (child.focusable && child.isTabStop)
                stops ~= child;

            collectTabStops(child, stops);
        }
    }

   /*
    * The same without those that somebody else in their group stands for: the one that has
    * the keyboard, so that the walk goes on from there, or the one it is to come to.
    */
    static Element[] onePerGroup(Element[] stops, Element current)
    {
        Element[TabGroup] chosen;
        auto groups = new TabGroup[](stops.length);

        foreach (i, stop; stops)
        {
            auto group = stop.tabGroup;
            if (!group)
                continue;

            groups[i] = group;

            auto known = group in chosen;
            if (known is null)
                chosen[group] = stop;
            else if (stop is current
                     || (*known !is current && stop.isTabEntry && !(*known).isTabEntry))
                *known = stop;
        }

        if (chosen.length == 0)
            return stops;

        Element[] kept;
        foreach (i, stop; stops)
            if (!groups[i] || chosen[groups[i]] is stop)
                kept ~= stop;

        return kept;
    }

   /*
    * Whether the walks above take an element into account at all.
    *
    * Not into one that is disabled, and not into one that is not on the screen:
    * the keyboard would land where nobody can see it, and Enter would press a
    * button that is not there.  isHitTestVisible is a stretch, being named for
    * the mouse, but what it means is "this layer is not there for input".
    */
    static bool takesKeys(const(Element) element)
    {
        return element.isEnabled && element.visible && element.opacity > 0
            && element.isHitTestVisible && element.isPlaced;
    }

private:

   /**
    * Takes the pointer for an element in this window's tree.
    *
    * One element holds it at a time, which is what makes "the captor" a field
    * rather than a set: the pointer is one thing and two elements cannot both
    * be dragging with it.  An element asking while somebody else holds it takes
    * it over, and the one it was taken from is told.
    */
    public override void captureAsRoot(Element target)
    {
        if (_destroyed || target is null || _mouseCaptor is target || !mayHaveInput(target))
            return;

        endCapture();

        _mouseCaptor = target;
        target.setMouseCaptured(true);
        _platform.captureMouse();
    }

   /**
    * Gives it up, but only for the element that has it.
    *
    * An element releasing a capture it never took would otherwise pull the
    * pointer out from under whoever really has it -- which is the sort of thing
    * that happens when a control releases on a path it also releases on
    * elsewhere.
    */
    public override void releaseCaptureAsRoot(Element target)
    {
        if (_mouseCaptor !is target || target is null)
            return;

        endCapture();

        if (!_destroyed)
            _platform.releaseMouseCapture();
    }

   /*
    * Forgets the captor and tells it, in that order -- so a handler that asks
    * for the capture back from inside its own lost notification is granting
    * itself something nobody currently holds, rather than fighting a field that
    * still names it.
    */
    void endCapture()
    {
        if (_mouseCaptor is null)
            return;

        auto was = _mouseCaptor;
        _mouseCaptor = null;

        was.setMouseCaptured(false);
        was.raiseEvent(new RoutedEventArgs(mouseCaptureLostEvent));
    }

   /*
    * The pointer went somewhere else entirely, so everything it was over is
    * left -- with the position it was last seen at, since there is no new one.
    */
    void platformMouseLeave()
    {
        _pointed = null;
        settleMouseOver();
    }

   /*
    * Moves the pointer, then reports that it moved.
    *
    * That order is the point.  Enter and leave settle first, so a MouseMove
    * handler reading isMouseOver -- on itself or on anything around it -- reads
    * where the pointer is now rather than where it was a moment ago.
    */
    void platformMouseMove(int x, int y)
    {
        _pointed = hitElement(x, y);
        _lastMouseX = x;
        _lastMouseY = y;

        // Hovering follows the pointer even while somebody holds it, which is
        // what lets a pressed button go dim when the pointer slides off it and
        // light up again when it comes back.  Only the move event itself goes
        // to the captor.
        settleMouseOver();

        raiseMouseEvent(mouseMoveEvent, MouseButton.none, x, y);
    }

   /*
    * Brings isMouseOver in line with where the pointer is and with who is
    * enabled there.
    *
    * A handler of an enter or a leave may enable or disable something and end
    * up here again.  It is not answered from inside, where half the elements
    * have been told and half have not; the loop comes round once more instead.
    * It is bounded because two handlers can undo each other for ever, and then
    * the next move of the mouse has the last word.
    */
    void settleMouseOver()
    {
        if (_settlingMouseOver)
            return;

        _settlingMouseOver = true;
        scope (exit) _settlingMouseOver = false;

        foreach (round; 0 .. 4)
        {
            Element under;

            // Something that has left the tree since the pointer was last seen
            // says nothing about what is there now.
            if (_pointed !is null)
                under = nearestEnabled(_pointed.root is this ? _pointed : _mouseOver);

            if (under is _mouseOver)
                return;

            auto was = _mouseOver;
            _mouseOver = under;
            updateMouseOver(was, under, _lastMouseX, _lastMouseY);
        }
    }

   /*
    * Raises a mouse event on whatever is under the pointer.
    *
    * The route starts at the deepest element and travels up, so a handler on
    * this window still hears about a click on a button four levels down -- and
    * hears it with args.source naming the button.  Before there was
    * hit-testing this raised on the window itself, which made every route one
    * step long and every bubbling event a direct one in disguise.
    */
    void raiseMouseEvent(immutable(RoutedEvent) event, MouseButton button, int x, int y)
    {
        if (auto target = mouseTarget(x, y))
            target.raiseEvent(new MouseEventArgs(event, button, x, y));
    }

   /*
    * Who a mouse event is for: whoever holds the pointer, or whatever is under
    * it.
    *
    * The capture wins even when the pointer is somewhere else entirely -- that
    * is the whole of what capturing means, and it is why a button dragged off
    * itself still hears the release.
    */
    Element mouseTarget(float x, float y)
    {
        return _mouseCaptor !is null ? _mouseCaptor : nearestEnabled(hitElement(x, y));
    }

   /*
    * The element itself, or the first one above it that is enabled.  Null when
    * the window is not.
    *
    * Up and not through: a disabled button still covers what lies behind it, so
    * a click on it goes to the panel it sits in, as it does in WPF.
    */
    static Element nearestEnabled(Element element)
    {
        while (element !is null && !element.isEnabled)
            element = element.above;

        return element;
    }

   /*
    * The element under a client-area point, or the window itself.
    *
    * A client point needs no adjustment on the way in: hitTest takes its
    * argument in the visual's parent space, and a window's placement is the
    * client area's origin.
    *
    * The walk up is for a hit that is a Visual and not an Element -- a
    * lightweight drawing node, once such things exist.  A routed event has to
    * start at an Element, so the nearest one above the hit is what carries the
    * route.  Today the loop never takes a second step, because every visual in
    * the tree is an element; it is here so that adding one that is not cannot
    * quietly break input.
    */
    Element hitElement(float x, float y)
    {
        for (Visual v = hitTest(Point(x, y)); v !is null; v = v.visualParent)
            if (auto element = cast(Element) v)
                return element;

        return this;
    }

   /*
    * Has the window look the way the theme in force is now.  Called at the start,
    * and whenever that or its colours change.
    */
    void settleWindowTheme()
    {
        setValue(themeProperty, ValueOrigin.theme, Value(Theme.current));
        settlePalettes();
    }

    void platformDestroyed()
    {
        _destroyed = true;
        Theme.unfollow(&settleWindowTheme);
        if (auto manager = LayoutManager.forCurrentThread())
            manager.removeSurface(this);
        endCapture();
        dropFocus();
        settleDefaulted();
        disposeRenderer();

        // Unregister this Window object from UIApplication
        if (_registered)
            UIApplication.instance.unregisterWindow(this);  

        _onClosed(this);
    }

   /*
    * Using a window whose native surface is gone would work on a stale
    * handle and quietly do nothing, so say so instead -- and point at the
    * call that was probably meant.
    */
    void verifyAlive() const
    {
        if (_destroyed)
            throw new Exception(
                "The window has been closed and cannot be shown again. "
                ~ "To take a window off the screen and bring it back, use hide().");
    }

    void platformPaintRequested(Region region)
    {
        // The renderer is created on the first real paint request: fakes
        // without a native handle (headless tests) never get here.
        if (_renderer is null)
        {
            if (_platform.nativeHandle is null)
                return;

            _renderer = createWindowRenderer(_platform);
        }

        _renderer.render(region, (DrawingContext context, Rect part) {
            context.clear(Color.white);
            renderSubtree(context, part);
        });
    }

    void disposeRenderer()
    {
        if (_renderer !is null)
        {
            _renderer.dispose();
            _renderer = null;
        }
    }

    void platformResized(int width, int height)
    {
        if (_renderer !is null)
            _renderer.resize(width, height);

        // Reflect the platform size into the properties without echoing it
        // back through the change callbacks.
        //
        // The window keeps Width and Height truthful instead of leaving them
        // at whatever was asked for: the property system notifies only on a
        // change, so a stale Width would turn re-assigning the original number
        // into a silent no-op.
        {
            _syncingFromPlatform = true;
            scope (exit) _syncingFromPlatform = false;

            setValue(widthProperty, Value(cast(float) width));
            setValue(heightProperty, Value(cast(float) height));
        }

        // Width and Height carry affectsMeasure, so the assignments above have
        // already marked this window and queued a pass.  It is run here rather
        // than left to the queue because a resize arrives inside the platform's
        // own message handling, and the frame showing the new size is the very
        // next thing the platform will ask for.
        //
        // Going through the pass rather than laying out directly means the
        // queued one is consumed instead of duplicated, that a resize which
        // does not change the numbers -- Windows sends plenty -- costs nothing,
        // and that anything else that went out of date since the last pass is
        // settled in this one rather than in a second after the paint.
        updateLayout();
    }

   /*
    * The window is the root of its tree: nothing above it dictates a size, so
    * the space the platform granted is the space the layout works within.
    *
    * Goes through the two root entry points rather than repeating their
    * arithmetic, so the constructor's path and the resize path cannot drift
    * apart.
    */
    void performLayout()
    {
        measureAsRoot();
        arrangeAsRoot();
    }

   /*
    * A window is the one element whose size is dictated from outside the tree,
    * so it is the one for which the last question it was asked is not the best
    * answer available.  Width and Height are, because platformResized keeps them
    * truthful about what the platform granted.
    *
    * The margin is added here and taken straight back out by the generic code
    * below, which is the point: a margin says where an element sits inside a
    * parent's slot, and a window has no parent to sit inside.  Left alone it
    * would inset the content at the top left and push the same amount off the
    * bottom right, since a window's Width is always set and so its content is
    * arranged at exactly that width.  Cancelling it makes a Margin on a Window
    * cost nothing instead of quietly costing the bottom right corner.  With no
    * margin -- which is every window that never sets one -- this is the same
    * arithmetic it always was.
    */
    public override void measureAsRoot()
    {
        immutable m = margin;
        measure(Size(width + m.horizontal, height + m.vertical));
    }

    /// ditto
    public override void arrangeAsRoot()
    {
        immutable m = margin;
        arrange(Rect(-m.left, -m.top, width + m.horizontal, height + m.vertical));
    }

   /*
    * The window is a surface, so a repaint asked of the tree stops here and
    * becomes a repaint asked of the platform.
    *
    * Silent on a destroyed window rather than throwing: this runs inside a
    * layout pass, and a throw would take that pass down for every other
    * window on the dispatcher and trip its scope(failure).  One closed window
    * is not grounds for losing everyone else's frame.
    */
    public override void repaintAsRoot(Rect region)
    {
        if (_destroyed)
            return;

        _platform.invalidate(region);

        // What is under the mouse can only be something else now where something
        // is drawn anew.
        if (_pointed !is null && region.contains(Point(_lastMouseX, _lastMouseY)))
            lookUnderMouse();
    }

   /*
    * Finds out what is under a mouse that stands still while the window changes,
    * once the pass under way is over: hearing of it may change the tree again.
    */
    void lookUnderMouse()
    {
        if (_lookingUnderMouse || dispatcher.hasShutdownStarted)
            return;

        _lookingUnderMouse = true;

        dispatcher.invokeAsync({
            _lookingUnderMouse = false;

            // It may have left in the meantime.
            if (_destroyed || _pointed is null)
                return;

            _pointed = hitElement(_lastMouseX, _lastMouseY);
            settleMouseOver();
        }, DispatcherPriority.input);
    }

    static void titleChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        auto window = cast(Window) cast() obj;
        if (window is null || window._syncingFromPlatform
            || window._platform is null || window._destroyed)
            return;

        window._platform.setTitle(newValue.get!string);
    }

    static void paletteChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        auto window = cast(Window) cast() obj;
        if (window is null || window._platform is null || window._destroyed)
            return;

        auto palette = window.palette;
        window._platform.setDark(palette !is null && palette.isDark);
    }

    static void sizeChanged(const(Object) obj, const(Value) oldValue, const(Value) newValue)
    {
        auto window = cast(Window) cast() obj;
        if (window is null || window._syncingFromPlatform
            || window._platform is null || window._destroyed)
            return;

        window._platform.setClientSize(cast(int) window.width, cast(int) window.height);
    }

    // Whether a key was the last thing pressed, and not a button of the mouse.
    // For all the windows of the thread together: a dialog opened with the
    // keyboard shows where the keyboard is from the start.
    static bool s_keyboardLast;

    PlatformWindow _platform;
    WindowRenderer _renderer;
    // What the pointer was on when it was last heard from, enabled or not.
    // Null before the pointer has ever been in the window, and again once it
    // has left.
    Element        _pointed;
    // The element that was told so, the nearest one that is enabled, so that
    // the next notification can work out what changed.
    Element        _mouseOver;
    // Whether the elements are being told right now.
    bool           _settlingMouseOver;
    // Whether what is under the mouse is about to be looked up again.
    bool           _lookingUnderMouse;
    // Whoever asked for every mouse event to come to it.  One at a time: the
    // pointer is one thing.
    Element        _mouseCaptor;
    // Where it was when it was last seen, so that leaving -- which carries no
    // position, the pointer being elsewhere by then -- has one to report.
    float          _lastMouseX = 0;
    float          _lastMouseY = 0;
    // Whoever the typing goes to.  Read through currentFocus and never
    // directly: this one may still name an element that has left the tree.
    Element        _focused;
    // Where the keyboard was when the window lost it, so that coming back from
    // another application lands where the user left off.
    Element        _focusOnReturn;
    // And whether it was to be seen there.
    bool           _visibleOnReturn;
    // Whether the window is the one being typed into.  Taken to be so until the
    // platform says otherwise.
    bool           _hasKeyboard = true;
    // Whoever has been told that the next Enter is theirs.
    Element        _defaulted;
    // Whether an Enter or an Escape is already being handed to the button that
    // wanted it, so that a button which does nothing with it cannot start the
    // journey over.
    bool           _dispatchingAction;
    Multicast!(void delegate(Window)) _onClosed;
    Multicast!WindowClosingHandler _onClosing;
    bool _syncingFromPlatform;
    bool _destroyed;
    bool _registered;
}

version (unittest)
{
    import cherry.core.threading : Dispatcher;
    import cherry.core.threading.testing : runQueued, withDispatcher;
    import cherry.ui.testing : TestPlatformWindow;
}

unittest
{
    // Defaults are pushed to the platform at creation; property changes
    // follow; show/close lifecycle raises onClosed.
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    assert(platform.title == "Window");
    assert(platform.width == 600 && platform.height == 400);

    window.setValue(Window.titleProperty, Value("Hello"));
    assert(platform.title == "Hello");

    window.setValue(Window.widthProperty, Value(1024.0f));
    assert(platform.width == 1024 && platform.height == 400);

    window.show();
    assert(platform.visible);

    bool closedSeen;
    window.onClosed ~= (Window w) { closedSeen = (w is window); };
    window.close();
    assert(platform.destroyed);
    assert(closedSeen);
}

unittest
{
    // A subclass that registers no properties of its own still resolves the
    // base class's per-type metadata.  Without it the change callbacks are
    // never found, and a window that sets its own title in its constructor --
    // which is what a subclass is for -- would never show it.
    static class DerivedWindow : Window
    {
        this(scope PlatformWindow delegate(PlatformWindowHost) platformFactory)
        {
            super(platformFactory);
        }
    }

    TestPlatformWindow platform;
    auto window = new DerivedWindow((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    assert(rttiForName(typeid(window).name) is null,
           "the subclass registers nothing, so it has no RTTI of its own");

    assert(platform.width == 600 && platform.height == 400,
           "and still starts at Window's size, not at Element's unset default");

    window.setValue(Window.titleProperty, Value("Derived"));
    assert(platform.title == "Derived");

    window.setValue(Window.widthProperty, Value(1024.0f));
    assert(platform.width == 1024);
}

unittest
{
    // A platform-driven resize updates the properties without echoing the
    // size back to the platform.
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    auto pushesBefore = platform.sizePushes;
    platform.host.onResized(1024, 768);

    assert(window.getValue(Window.widthProperty).get!float == 1024);
    assert(window.getValue(Window.heightProperty).get!float == 768);
    assert(platform.sizePushes == pushesBefore);   // no echo
}

unittest
{
    // Native mouse input becomes routed events raised on the window.
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    MouseEventArgs seen;
    window.onMouseDown ~= (Element sender, RoutedEventArgs args) {
        seen = cast(MouseEventArgs) args;
    };

    platform.host.onMouseDown(MouseButton.left, 10, 20);

    assert(seen !is null);
    assert(seen.button == MouseButton.left);
    assert(seen.x == 10 && seen.y == 20);
    assert(seen.source is window);
    assert(!seen.handled);
}

unittest
{
    // A click lands on the deepest element under it and travels up from there,
    // so a handler on the window hears about it and learns where it started.
    //
    // Two bands stacked down the left of a container: the click at (30, 70) is
    // inside the container and inside the second band.
    //
    // Placed by margins rather than by a StackPanel, because this module
    // imports no control beyond the ContentControl it is -- the banner in
    // controls/stackpanel.d explains what that rule is protecting, and a test
    // import is still an import.
    static class Band : Element
    {
        this(float top)
        {
            height = 50;
            margin = Thickness(0, top, 0, 0);
            verticalAlignment = VerticalAlignment.top;
        }
    }

    auto w = makeWindow();

    auto container = new TestContainer;
    container.width = 100;
    container.height = 100;
    container.horizontalAlignment = HorizontalAlignment.left;
    container.verticalAlignment = VerticalAlignment.top;

    auto first = new Band(0);
    auto second = new Band(50);
    container.children.add(first);
    container.children.add(second);
    w.window.content = container;
    w.window.updateLayout();

    assert(second.arrangedRect == Rect(0, 50, 100, 50), "the bands do not overlap");

    Element[] route;
    MouseEventArgs seen;

    w.window.onMouseDown ~= (Element sender, RoutedEventArgs args) {
        route ~= sender;
        seen = cast(MouseEventArgs) args;
    };
    container.onMouseDown ~= (Element sender, RoutedEventArgs args) { route ~= sender; };
    second.onMouseDown ~= (Element sender, RoutedEventArgs args) { route ~= sender; };
    first.onMouseDown ~= (Element sender, RoutedEventArgs args) { route ~= sender; };

    w.platform.host.onMouseDown(MouseButton.left, 30, 70);

    assert(route == [cast(Element) second, container, w.window],
           "from the band up, and the sibling band never hears it");
    assert(seen.source is second, "and the args name where it started");
    assert(seen.getPosition(second) == Point(30, 20), "twenty down into the second band");
    assert(seen.getPosition(w.window) == Point(30, 70), "which is the client point");

    // Outside the panel there is only the window left to hit.
    route = null;
    w.platform.host.onMouseDown(MouseButton.left, 300, 200);
    assert(route == [cast(Element) w.window]);
}

version (unittest)
{
   /*
    * A box at a fixed place in its parent, and a log of what the pointer told
    * it.  Two of these side by side inside a third is the smallest tree that
    * has a shared ancestor to keep quiet about.
    */
    private class Zone : TestContainer
    {
        string  name;
        string[]* log;

        this(string name, string[]* log, Rect place = Rect.init)
        {
            this.name = name;
            this.log = log;

            if (!place.empty)
            {
                width = place.width;
                height = place.height;
                margin = Thickness(place.x, place.y, 0, 0);
                horizontalAlignment = HorizontalAlignment.left;
                verticalAlignment = VerticalAlignment.top;
            }

            this.onMouseEnter ~= (Element sender, RoutedEventArgs args) {
                *this.log ~= "enter:" ~ this.name;
            };
            this.onMouseLeave ~= (Element sender, RoutedEventArgs args) {
                *this.log ~= "leave:" ~ this.name;
            };
        }
    }
}

unittest
{
    // Moving between two children of the same parent tells the two children
    // and leaves the parent alone -- the pointer never left it.
    string[] log;

    auto w = makeWindow();
    auto host = new Zone("host", &log, Rect(0, 0, 200, 100));
    auto left = new Zone("left", &log, Rect(0, 0, 100, 100));
    auto right = new Zone("right", &log, Rect(100, 0, 100, 100));
    host.children.add(left);
    host.children.add(right);
    w.window.content = host;
    w.window.updateLayout();

    // In from outside: everything from the window down learns about it, and
    // the outermost hears first.
    w.platform.host.onMouseMove(50, 50);
    assert(log == ["enter:host", "enter:left"]);
    assert(left.isMouseOver && host.isMouseOver && w.window.isMouseOver);

    // Across the boundary: one leaves, one arrives, and host says nothing.
    log = null;
    w.platform.host.onMouseMove(150, 50);
    assert(log == ["leave:left", "enter:right"]);
    assert(right.isMouseOver && host.isMouseOver);
    assert(!left.isMouseOver);

    // Within the same element there is nothing to report at all.
    log = null;
    w.platform.host.onMouseMove(160, 60);
    assert(log == []);

    // Out of the tree but still in the window: the deepest first on the way
    // out, and the window itself is still under the pointer.
    log = null;
    w.platform.host.onMouseMove(400, 300);
    assert(log == ["leave:right", "leave:host"]);
    assert(!right.isMouseOver && !host.isMouseOver);
    assert(w.window.isMouseOver, "the pointer is still inside the window");
}

unittest
{
    // A move handler reads the pointer's state as it is now, not as it was --
    // which is what the ordering inside platformMouseMove buys.
    string[] log;

    auto w = makeWindow();
    auto zone = new Zone("zone", &log, Rect(0, 0, 100, 100));
    w.window.content = zone;
    w.window.updateLayout();

    bool overWhenMoved;
    zone.onMouseMove ~= (Element sender, RoutedEventArgs args) {
        overWhenMoved = (cast(Element) sender).isMouseOver;
    };

    w.platform.host.onMouseMove(50, 50);
    assert(overWhenMoved, "enter had already run by the time move was raised");
}

unittest
{
    // The pointer leaving the window takes the whole chain with it, window
    // included -- there is nothing left for it to be over.
    string[] log;

    auto w = makeWindow();
    auto host = new Zone("host", &log, Rect(0, 0, 200, 100));
    auto inner = new Zone("inner", &log, Rect(0, 0, 100, 100));
    host.children.add(inner);
    w.window.content = host;
    w.window.updateLayout();

    w.platform.host.onMouseMove(50, 50);
    assert(inner.isMouseOver && host.isMouseOver && w.window.isMouseOver);

    log = null;
    w.platform.host.onMouseLeave();

    assert(log == ["leave:inner", "leave:host"], "deepest first, as on any other exit");
    assert(!inner.isMouseOver && !host.isMouseOver);
    assert(!w.window.isMouseOver, "and the window is not under the pointer either");

    // Leaving again with nothing over is not an error and reports nothing.
    log = null;
    w.platform.host.onMouseLeave();
    assert(log == []);

    // Coming back starts the chain over.
    w.platform.host.onMouseMove(50, 50);
    assert(log == ["enter:host", "enter:inner"]);
}

unittest
{
    // Capturing sends every mouse event to one element wherever the pointer
    // goes -- and lets go of that when the capture ends.
    string[] log;

    auto w = makeWindow();
    auto zone = new Zone("zone", &log, Rect(0, 0, 100, 100));
    w.window.content = zone;
    w.window.updateLayout();

    Element[] heard;
    zone.onMouseUp ~= (Element sender, RoutedEventArgs args) { heard ~= sender; };
    w.window.onMouseUp ~= (Element sender, RoutedEventArgs args) { heard ~= sender; };

    // Far outside the zone, so without a capture the window would be the one
    // to hear it.
    w.platform.host.onMouseUp(MouseButton.left, 400, 300);
    assert(heard == [cast(Element) w.window], "nothing captured, so whatever is under it");

    heard = null;
    zone.captureMouse();

    assert(zone.isMouseCaptured);
    assert(w.platform.captures == 1, "and the platform was told");

    w.platform.host.onMouseUp(MouseButton.left, 400, 300);
    assert(heard == [cast(Element) zone, w.window],
           "the captor hears it although the pointer is nowhere near, and it still bubbles");

    zone.releaseMouseCapture();
    assert(!zone.isMouseCaptured);
    assert(w.platform.releases == 1);

    heard = null;
    w.platform.host.onMouseUp(MouseButton.left, 400, 300);
    assert(heard == [cast(Element) w.window], "back to whatever is under it");
}

unittest
{
    // Hovering keeps following the pointer while somebody holds it -- which is
    // what lets a pressed button dim when the pointer slides off and light up
    // again when it comes back.
    string[] log;

    auto w = makeWindow();
    auto zone = new Zone("zone", &log, Rect(0, 0, 100, 100));
    w.window.content = zone;
    w.window.updateLayout();

    w.platform.host.onMouseMove(50, 50);
    assert(zone.isMouseOver);

    zone.captureMouse();
    log = null;

    w.platform.host.onMouseMove(400, 300);
    assert(!zone.isMouseOver, "the pointer really is elsewhere, capture or not");
    assert(log == ["leave:zone"]);

    w.platform.host.onMouseMove(60, 60);
    assert(zone.isMouseOver);
    assert(log == ["leave:zone", "enter:zone"]);
}

unittest
{
    // A capture can end without being released, and the element is told --
    // which is the only way it can undo what it started.
    string[] log;

    auto w = makeWindow();
    auto host = new TestContainer;
    auto zone = new Zone("zone", &log, Rect(0, 0, 100, 100));
    host.children.add(zone);
    w.window.content = host;
    w.window.updateLayout();

    int lost;
    zone.onMouseCaptureLost ~= (Element sender, RoutedEventArgs args) { ++lost; };

    zone.captureMouse();
    w.platform.host.onMouseCaptureLost();

    assert(lost == 1);
    assert(!zone.isMouseCaptured);
    assert(w.platform.releases == 0, "the platform already did it -- asking again would be wrong");

    // Releasing one nobody holds does nothing, and neither does releasing one
    // somebody else holds.
    zone.releaseMouseCapture();
    assert(lost == 1 && w.platform.releases == 0);

    auto other = new Zone("other", &log, Rect(0, 0, 10, 10));
    host.children.add(other);

    zone.captureMouse();
    other.releaseMouseCapture();
    assert(zone.isMouseCaptured, "not yours to give away");

    // But taking it over is allowed, and the one it was taken from is told.
    other.captureMouse();
    assert(lost == 2 && !zone.isMouseCaptured && other.isMouseCaptured);
}

unittest
{
    // invalidate() forwards to the platform, and asks for all of it rather
    // than for a region.
    //
    // Counted against what was already there rather than from zero: laying a
    // brand new window out has its own reasons to ask for a repaint, and
    // whether that request has reached the platform by the time this line
    // runs is not this test's business.
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    auto before = platform.invalidations;
    window.invalidate();

    assert(platform.invalidations == before + 1);
    assert(platform.invalidatedRegions[$ - 1].empty,
           "all of it, not a region: invalidate() names no rectangle");

    // A paint request on a handle-less fake is a no-op (no renderer).
    platform.host.onPaintRequested(Region(Rect(0, 0, 10, 10)));
}

unittest
{
    // @event members surface through the class RTTI (for JUICE and tooling).
    import std.algorithm : canFind;

    assert(getRtti!Window.eventNames.canFind("onClosed"));
}

unittest
{
    // The application-level notifications reach the callbacks an application
    // wires up, and a window with nothing wired stays out of the way.
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    assert(platform.host.onSessionEnding(SessionEndReason.logoff),
           "a window nobody listens through must not object to the session ending");

    bool[] activations;
    window.activatedCallback = (bool active) { activations ~= active; };

    platform.host.onActivationChanged(true);
    platform.host.onActivationChanged(false);
    assert(activations == [true, false]);

    SessionEndReason seen;
    window.sessionEndingCallback = (SessionEndReason reason) {
        seen = reason;
        return false;          // the application objects
    };

    assert(!platform.host.onSessionEnding(SessionEndReason.shutdown),
           "the application's refusal reaches the platform");
    assert(seen == SessionEndReason.shutdown);
}

unittest // a handler can refuse the close, whoever asked for it
{
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    bool refuse = true;
    int asked;
    bool closed;

    window.onClosing ~= (Window w, ref bool cancel) { asked++; cancel = refuse; };
    window.onClosed ~= (Window w) { closed = true; };

    // The window's own close button takes the same route as close() does.
    platform.host.onCloseRequested();
    assert(asked == 1);
    assert(!platform.destroyed && !closed, "a refused close leaves the window alone");

    window.close();
    assert(asked == 2, "asking programmatically is asked all the same");
    assert(!platform.destroyed);

    refuse = false;
    window.close();
    assert(platform.destroyed && closed, "and it goes when nobody objects");
}

unittest // refusing and hiding is how a close button tucks a window away
{
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    window.onClosing ~= (Window w, ref bool cancel) { cancel = true; w.hide(); };

    window.show();
    assert(platform.visible);

    platform.host.onCloseRequested();
    assert(!platform.visible, "the window went away...");
    assert(!platform.destroyed, "...without being destroyed");

    window.show();
    assert(platform.visible, "and it comes back, the same window as before");
}

unittest // any one handler is enough to refuse, and the later ones can tell
{
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    bool lastSawTheRefusal;

    window.onClosing ~= (Window w, ref bool cancel) { };
    window.onClosing ~= (Window w, ref bool cancel) { cancel = true; };
    window.onClosing ~= (Window w, ref bool cancel) { lastSawTheRefusal = cancel; };

    window.close();

    assert(lastSawTheRefusal, "a handler sees that an earlier one objected");
    assert(!platform.destroyed);
}

unittest // shutting down goes past the refusal
{
    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    bool asked;
    window.onClosing ~= (Window w, ref bool cancel) { asked = true; cancel = true; };

    window.forceClose();

    assert(!asked, "a window does not get to veto the application shutting down");
    assert(platform.destroyed);
}

unittest // a closed window says so instead of working on a stale handle
{
    import std.exception : assertThrown;

    TestPlatformWindow platform;
    auto window = new Window((PlatformWindowHost host) {
        platform = new TestPlatformWindow(host);
        return cast(PlatformWindow) platform;
    });

    window.close();
    assert(platform.destroyed);

    assertThrown(window.show(), "showing a closed window must not silently do nothing");
    assertThrown(window.hide());

    // Closing what is already closed is simply nothing to do.
    window.close();
    window.forceClose();
}

version (unittest)
{
    import cherry.core.threading.testing : pumpUntilIdle;
    import cherry.ui.layout : LayoutManager;
    import cherry.ui.testing : makeWindow, TestWindow, withApplication;
}

unittest
{
    // A brand new window is laid out, so an element added to one can be asked
    // what size it came out at without waiting for the platform to say
    // anything.
    auto w = makeWindow();
    assert(w.window.isMeasureValid && w.window.isArrangeValid);

    auto child = new Element;
    w.window.content = child;
    w.window.updateLayout();

    assert(child.actualWidth == 600 && child.actualHeight == 400);
}

unittest
{
    // A resize from the platform is settled on the spot.  It arrives inside
    // the platform's own message handling and the frame showing the new size
    // is the next thing the platform will ask for, so there is nothing to be
    // gained by making it wait its turn.
    auto w = makeWindow();
    auto child = new Element;
    w.window.content = child;
    w.window.updateLayout();

    w.platform.host.onResized(1024, 768);

    assert(child.actualWidth == 1024 && child.actualHeight == 768,
           "no pump, and the tree has already taken the new shape");
    assert(w.window.width == 1024 && w.window.height == 768);
}

unittest
{
    // Setting the size from the application side queues a pass instead of
    // laying out inline: nothing is waiting on the answer, and whatever else
    // changes in this turn of the loop should be settled with it.
    withApplication((app, loop) {
        auto w = makeWindow();
        auto child = new Element;
        w.window.content = child;
        w.window.updateLayout();

        w.window.width = 800;

        assert(!w.window.isMeasureValid, "marked, and not yet answered");
        assert(child.actualWidth == 600, "still the size it was arranged at");
        assert(LayoutManager.forCurrentThread().isPassPending);

        pumpUntilIdle(app.dispatcher);

        assert(w.window.isMeasureValid && w.window.isArrangeValid);
        assert(child.actualWidth == 800);
    });
}

unittest
{
    // The whole round trip a real platform makes: the property pushes a size,
    // the platform answers with the resize, and the tree is laid out -- with
    // no pump, because the answer came back inside the assignment.
    auto w = makeWindow();
    auto child = new Element;
    w.window.content = child;
    w.window.updateLayout();

    w.platform.echoResize = true;
    auto pushesBefore = w.platform.sizePushes;

    w.window.width = 800;

    assert(child.actualWidth == 800);
    assert(w.platform.sizePushes == pushesBefore + 1,
           "the size that came back does not get pushed out again");
}

unittest
{
    // A resize to the size it already is costs nothing.  Windows sends plenty
    // of those, and the old code laid the whole tree out for every one.
    static class Counter : Element
    {
        int arranges;

        protected override Size arrangeOverride(Size finalSize)
        {
            arranges++;
            return super.arrangeOverride(finalSize);
        }
    }

    auto w = makeWindow();
    auto child = new Counter;
    w.window.content = child;
    w.window.updateLayout();

    auto before = child.arranges;
    w.platform.host.onResized(600, 400);

    assert(child.arranges == before, "same numbers, nothing to work out");
}

unittest
{
    // A margin on a window costs nothing.  It says where an element sits
    // inside a parent's slot, and a window has no parent to sit inside; left
    // to the generic code it would inset the content at the top left and push
    // the same amount off the bottom right.
    auto w = makeWindow();
    auto child = new Element;
    w.window.content = child;
    w.window.updateLayout();

    w.window.margin = Thickness(10);
    w.window.updateLayout();

    assert(w.window.actualWidth == 600 && w.window.actualHeight == 400);
    assert(child.arrangedRect == Rect(0, 0, 600, 400), "still the whole client area");
}

unittest
{
    // A minimum larger than the window constrains the content, not the native
    // frame: the tree is laid out at the minimum and overflows the client
    // area.  Pushing the minimum out to the OS, so the user cannot drag the
    // window below it, needs a platform seam that does not exist yet --
    // PlatformWindow knows setClientSize and nothing about limits.
    auto w = makeWindow();
    auto child = new Element;
    w.window.content = child;
    w.window.updateLayout();

    w.window.minWidth = 1000;
    w.window.updateLayout();

    assert(child.actualWidth == 1000, "laid out at the minimum");
    assert(w.platform.width == 600, "and the native window was left where it was");
}

version (unittest)
{
    import cherry.platform.render : FakeSolidPaint, RecordingContext;

   /// Draws its own bounds, so a test can read back where they landed.
    private static class RenderMarker : Element
    {
        protected override void onRender(DrawingContext context)
        {
            context.fillRectangle(Rect(0, 0, actualWidth, actualHeight), new FakeSolidPaint(Color.black));
        }
    }
}

unittest
{
    // A margin on a window costs nothing, drawing included.
    //
    // arrangeAsRoot passes a deliberately negative origin to cancel the
    // margin, and the arithmetic looks alarming: -m.left + m.left + 0 == 0.
    // Until now nothing rendered through arrangedRect, so a mistake there
    // would have been invisible to the whole suite.
    auto w = makeWindow();
    auto child = new RenderMarker;
    w.window.content = child;
    w.window.updateLayout();

    auto plain = new RecordingContext;
    w.window.renderSubtree(plain);
    assert(plain.entries[0].rect == Rect(0, 0, 600, 400));

    w.window.margin = Thickness(10);
    w.window.updateLayout();
    assert(w.window.arrangedRect == Rect(0, 0, 600, 400));

    auto margined = new RecordingContext;
    w.window.renderSubtree(margined);
    assert(margined.entries[0].rect == plain.entries[0].rect);
    assert(margined.depth == 0);
}

unittest
{
    // An edge this change makes visible for the first time, recorded so that
    // whoever meets it finds an explanation rather than a mystery.
    //
    // The margin cancellation does not cover an alignment other than stretch
    // combined with a size the client area cannot satisfy.  A minimum of 1000
    // in a 600-wide window aligned right is asked to sit 400 to the left of
    // the origin, so the tree draws off the left edge.  That is not the
    // window origin misbehaving -- it is alignment doing exactly what
    // alignment means, and arrangedRect has said so since it was written.
    // Only now does anything read it.
    auto w = makeWindow();
    auto child = new RenderMarker;
    w.window.content = child;
    w.window.updateLayout();

    w.window.minWidth = 1000;
    w.window.horizontalAlignment = HorizontalAlignment.right;
    w.window.updateLayout();

    assert(w.window.arrangedRect.x == -400);

    auto ctx = new RecordingContext;
    w.window.renderSubtree(ctx);
    assert(ctx.entries[0].rect == Rect(-400, 0, 1000, 400));
}

unittest
{
    // The keyboard goes to one element of the window, and the window is what
    // decides -- element.d only asks.
    auto w = makeWindow();

    auto host = new TestContainer;
    auto field = new Element;
    auto other = new Element;
    field.focusable = true;
    other.focusable = true;
    host.children.add(field);
    host.children.add(other);
    w.window.content = host;

    string[] log;
    field.onGotFocus ~= (Element sender, RoutedEventArgs args) { log ~= "field:got"; };
    field.onLostFocus ~= (Element sender, RoutedEventArgs args) { log ~= "field:lost"; };
    other.onGotFocus ~= (Element sender, RoutedEventArgs args) { log ~= "other:got"; };

    assert(field.focus());
    assert(field.isFocused && w.window.focusedElement is field);
    assert(log == ["field:got"]);

    // Asking again is granted and says nothing: the state asked for already
    // holds, and nothing changed to report.
    log = null;
    assert(field.focus());
    assert(log.length == 0);

    // Moving it tells the one losing it before the one taking it, so either
    // handler finds the state already settled.
    assert(other.focus());
    assert(log == ["field:lost", "other:got"]);
    assert(!field.isFocused && other.isFocused);

    // Nothing that cannot take the keyboard takes it away either.
    auto structure = new Element;
    host.children.add(structure);
    assert(!structure.focus());
    assert(other.isFocused, "a refused request changes nothing");

    other.unfocus();
    assert(w.window.focusedElement is null);
    assert(!other.isFocused);
}

unittest
{
    // A key travels from the focused element up, the way a click travels from
    // the element that was hit -- so a handler on the window hears it with
    // args.source naming where it started.
    auto w = makeWindow();

    auto panel = new TestContainer;
    auto field = new Element;
    field.focusable = true;
    panel.children.add(field);
    w.window.content = panel;

    Element source;
    Key seen;
    w.window.onKeyDown ~= (Element sender, RoutedEventArgs args) {
        source = args.source;
        seen = (cast(KeyEventArgs) args).key;
    };

    // With nothing focused the window itself is where a key starts: an
    // application with no focusable element still gets its keys.
    w.platform.host.onKeyDown(Key.f1, ModifierKeys.none, false);
    assert(source is w.window && seen == Key.f1);

    field.focus();
    w.platform.host.onKeyDown(Key.a, ModifierKeys.control, false);

    assert(source is field, "and now it starts where the keyboard is");
    assert(seen == Key.a);

    // What was typed arrives separately from which key was struck.
    string typed;
    field.onTextInput ~= (Element sender, RoutedEventArgs args) {
        typed = (cast(TextInputEventArgs) args).text;
    };

    w.platform.host.onTextInput("a");
    assert(typed == "a");
}

unittest
{
    // The platform is told whether anything took the key, because what nothing
    // took still belongs to Windows -- that is what keeps Alt+F4 working.
    auto w = makeWindow();

    auto field = new Element;
    field.focusable = true;
    w.window.content = field;
    field.focus();

    assert(!w.platform.host.onKeyDown(Key.f4, ModifierKeys.alt, false),
           "nobody handled it, so the window manager still gets its turn");

    field.onKeyDown ~= (Element sender, RoutedEventArgs args) { args.handled = true; };

    assert(w.platform.host.onKeyDown(Key.f4, ModifierKeys.alt, false));
    assert(!w.platform.host.onKeyUp(Key.f4, ModifierKeys.alt), "and up is asked separately");
}

unittest
{
    // An element taken out of the tree stops being focused, without every
    // detach having to search its subtree for the one that was.
    auto w = makeWindow();

    auto panel = new TestContainer;
    auto field = new Element;
    field.focusable = true;
    panel.children.add(field);
    w.window.content = panel;

    field.focus();
    assert(w.window.focusedElement is field);

    // Detached along with its parent, which is the case a check on the element
    // alone would miss.
    panel.detach();

    assert(w.window.focusedElement is null, "it is not in this window any more");
    assert(!field.isFocused, "and it stops claiming to be focused");

    // A key now starts at the window again rather than going nowhere.
    Element source;
    w.window.onKeyDown ~= (Element sender, RoutedEventArgs args) { source = args.source; };
    w.platform.host.onKeyDown(Key.b, ModifierKeys.none, false);
    assert(source is w.window);
}

unittest
{
    // A window that is not the one being typed into has nothing focused, so
    // nothing in it draws a focus ring -- and coming back lands where the user
    // left off rather than nowhere.
    auto w = makeWindow();

    auto field = new Element;
    field.focusable = true;
    w.window.content = field;
    field.focus();

    string[] log;
    field.onGotFocus ~= (Element sender, RoutedEventArgs args) { log ~= "got"; };
    field.onLostFocus ~= (Element sender, RoutedEventArgs args) { log ~= "lost"; };

    w.platform.host.onFocusChanged(false);

    assert(!field.isFocused);
    assert(w.window.focusedElement is null);
    assert(log == ["lost"]);

    w.platform.host.onFocusChanged(true);

    assert(field.isFocused, "back where it was");
    assert(log == ["lost", "got"]);
}

unittest
{
    // A window with nothing focused loses and regains the keyboard without
    // inventing a focus for itself on the way back.
    auto w = makeWindow();

    w.platform.host.onFocusChanged(false);
    w.platform.host.onFocusChanged(true);

    assert(w.window.focusedElement is null);
}

unittest
{
    // Tab walks in document order and wraps; Shift+Tab walks back.
    auto w = makeWindow();

    auto host = new TestContainer;
    auto panel = new TestContainer;
    auto first = new Element;
    auto second = new Element;
    auto third = new Element;

    // Nested, to show the order is the tree's and not the child list of any
    // one element: panel comes before what is inside it.
    w.window.content = host;
    host.children.add(panel);
    panel.children.add(first);
    panel.children.add(second);
    host.children.add(third);

    foreach (e; [first, second, third])
        e.focusable = true;

    assert(w.window.focusedElement is null);

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is first, "the first press lands on the first stop");

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is second);

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is third, "out of the panel and on to what follows it");

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is first, "and round again");

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.shift, false);
    assert(w.window.focusedElement is third, "backwards wraps the other way");

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.shift, false);
    assert(w.window.focusedElement is second);

    // The window claims the key, so it does not reach the platform.
    assert(w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false));
}

unittest
{
    // What the walk skips: something that cannot take the keyboard, something
    // that can but asked to be left out, and a whole layer that is not there
    // for input -- children and all.
    auto w = makeWindow();

    auto structure = new Element;              // not focusable
    auto skipped = new Element;                // focusable, not a tab stop
    auto hidden = new TestContainer;           // a layer out of the way
    auto insideHidden = new Element;
    auto reachable = new Element;

    auto host = new TestContainer;
    host.children.add(structure);
    host.children.add(skipped);
    host.children.add(hidden);
    hidden.children.add(insideHidden);
    host.children.add(reachable);
    w.window.content = host;

    skipped.focusable = true;
    skipped.isTabStop = false;

    hidden.focusable = true;
    hidden.isHitTestVisible = false;
    insideHidden.focusable = true;

    reachable.focusable = true;

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is reachable, "the only stop there is");

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(w.window.focusedElement is reachable, "and it stays there");

    // A layer out of the way takes its children with it -- that is what makes
    // it a layer and not a flag on one element.
    assert(!insideHidden.isFocused);
}

unittest
{
    // A group is one stop, however many are in it and wherever they are: the one that says
    // so, or the first.
    static class Stop : Element
    {
        this(string name, bool isEntry = false)
        {
            _name = name;
            _isEntry = isEntry;
            focusable = true;
        }

        override @property TabGroup tabGroup() { return TabGroup(null, _name); }
        override @property bool isTabEntry() const { return _isEntry; }

        string _name;
        bool _isEntry;
    }

    auto w = makeWindow();
    auto a1 = new Stop("a"), a2 = new Stop("a", true), a3 = new Stop("a");
    auto b1 = new Stop("b"), b2 = new Stop("b");
    auto alone = new Stop("");

    auto panel = new TestContainer, host = new TestContainer;
    foreach (stop; [a1, a2, b1])
        panel.children.add(stop);
    host.children.add(panel);
    foreach (stop; [alone, b2, a3])
        host.children.add(stop);
    w.window.content = host;

    Element tab(ModifierKeys modifiers = ModifierKeys.none)
    {
        w.platform.host.onKeyDown(Key.tab, modifiers, false);
        return w.window.focusedElement;
    }

    assert(tab is a2 && tab is b1 && tab is alone && tab is a2, "round without the others");
    assert(tab(ModifierKeys.shift) is alone && tab(ModifierKeys.shift) is b1);

    // From one that Tab would not have come to it goes on from there.
    a3.focus();
    assert(tab is b1);
    a3.focus();
    assert(tab(ModifierKeys.shift) is alone);
    b2.focus();
    assert(tab is a2);

    // What the keyboard passes by does not stand for anybody.
    a2.enabled = false;
    b2.unfocus();
    assert(tab is a1);
    w.window.focusedElement.unfocus();
    panel.visible = false;
    assert(tab is alone && tab is b2 && tab is a3 && tab is alone);
}

unittest
{
    // With nowhere to go, Tab is left alone -- so a window with no focusable
    // element still passes the key on rather than swallowing it.
    auto w = makeWindow();
    w.window.content = new Element;

    assert(!w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false));
    assert(w.window.focusedElement is null);
}

unittest
{
    // A control that wants Tab for itself claims it on the way up, and the
    // window never gets to move the focus.
    auto w = makeWindow();

    auto first = new Element;
    auto second = new Element;
    first.focusable = true;
    second.focusable = true;

    auto host = new TestContainer;
    host.children.add(first);
    host.children.add(second);
    w.window.content = host;

    first.focus();
    first.onKeyDown ~= (Element sender, RoutedEventArgs args) { args.handled = true; };

    w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);

    assert(w.window.focusedElement is first, "claimed before it ever reached the window");
}

unittest
{
    // A window is a control with content, down to the padding and the fill --
    // except that it does not take the keyboard for itself.
    import cherry.ui.media.brush : SolidColorBrush;

    auto w = makeWindow();
    auto field = new RenderMarker;
    field.focusable = true;
    field.width = 100;
    field.height = 40;
    field.horizontalAlignment = HorizontalAlignment.left;
    field.verticalAlignment = VerticalAlignment.top;

    w.window.padding = Thickness(10, 20);
    w.window.background = new SolidColorBrush(Color.white);
    w.window.content = field;
    w.window.updateLayout();

    assert(field.arrangedRect == Rect(10, 20, 100, 40));

    auto context = new RecordingContext;
    w.window.renderSubtree(context);
    assert(context.entries.length == 2, "the fill, and the content over it");
    assert(context.entries[0].rect == Rect(0, 0, 600, 400));

    assert(!w.window.focusable);
    field.focus();
    w.platform.host.onMouseDown(MouseButton.left, 300, 200);
    assert(field.isFocused, "a click beside it leaves the keyboard where it was");

    // One content, so another takes its place.
    auto other = new Element;
    w.window.content = other;
    assert(field.parent is null && w.window.focusedElement is null);
    assert(w.window.childCount == 1 && other.root is w.window);
}

version (unittest)
{
   /*
    * Two zones side by side in a third, each able to take the keyboard, with
    * the pointer nowhere yet.
    */
    private struct Pair
    {
        TestWindow w;
        Zone host;
        Zone left;
        Zone right;

        @property PlatformWindowHost input() { return w.platform.host; }
    }

    private Pair makePair(string[]* log)
    {
        auto pair = Pair(makeWindow(),
                         new Zone("host", log, Rect(0, 0, 200, 100)),
                         new Zone("left", log, Rect(0, 0, 100, 100)),
                         new Zone("right", log, Rect(100, 0, 100, 100)));

        pair.host.children.add(pair.left);
        pair.host.children.add(pair.right);
        pair.left.focusable = true;
        pair.right.focusable = true;
        pair.w.window.content = pair.host;
        pair.w.window.updateLayout();
        return pair;
    }
}

unittest
{
    // A disabled element is passed by and not looked through: the panel it sits
    // in gets the click and the hover, and what lies behind it gets neither.
    string[] log;
    auto p = makePair(&log);

    auto behind = new Zone("behind", &log, Rect(0, 0, 100, 100));
    p.host.children.insert(behind, 0);
    p.w.window.updateLayout();

    p.left.enabled = false;

    Element[] pressed;
    foreach (zone; [p.host, p.left, behind])
        zone.onMouseDown ~= (Element sender, RoutedEventArgs args) { pressed ~= sender; };

    p.input.onMouseMove(50, 50);
    p.input.onMouseDown(MouseButton.left, 50, 50);

    assert(log == ["enter:host"]);
    assert(pressed == [cast(Element) p.host]);
}

unittest
{
    // Disabled in the middle of everything: the pointer was held, the keyboard
    // was there and the mouse was over it.  All three go, with the usual news,
    // and the mouse does not have to move for it.
    string[] log;
    auto p = makePair(&log);

    p.input.onMouseMove(50, 50);
    p.left.focus();
    p.left.captureMouse();
    assert(p.w.platform.mouseCaptured);

    p.left.onMouseCaptureLost ~= (Element sender, RoutedEventArgs args) { log ~= "capture lost"; };
    p.left.onLostFocus ~= (Element sender, RoutedEventArgs args) { log ~= "focus lost"; };

    log = null;
    p.left.enabled = false;

    assert(log == ["capture lost", "focus lost", "leave:left"]);
    assert(!p.left.isMouseCaptured && !p.w.platform.mouseCaptured);
    assert(!p.left.isFocused && p.w.window.focusedElement is null);
    assert(!p.left.isMouseOver && p.host.isMouseOver);

    // And none of them can be had by asking.
    p.left.captureMouse();
    assert(!p.left.isMouseCaptured && !p.w.platform.mouseCaptured);
    assert(!p.left.focus());

    // Enabled again under a mouse that has not moved.
    log = null;
    p.left.enabled = true;
    assert(log == ["enter:left"]);
    assert(p.left.isMouseOver);

    // With the pointer out of the window there is nothing to come back to.
    p.input.onMouseLeave();
    log = null;
    p.left.enabled = false;
    p.left.enabled = true;
    assert(log == [] && !p.left.isMouseOver);
}

unittest
{
    // The same when it is a panel further up, and when the element is moved
    // into one that is already off.
    string[] log;
    auto p = makePair(&log);

    p.left.focus();
    p.host.enabled = false;
    assert(!p.left.isFocused);

    p.host.enabled = true;
    p.right.enabled = false;
    p.left.focus();
    assert(p.left.isFocused);

    p.host.children.remove(p.left);
    p.right.children.add(p.left);
    assert(!p.left.isFocused && p.w.window.focusedElement is null);
}

unittest
{
    // Tab and Enter look past what is disabled, and past what is not on the
    // screen.
    static class Action : Element
    {
        int entered;

        this()
        {
            focusable = true;
            this.onKeyDown ~= (Element sender, RoutedEventArgs args) {
                if ((cast(KeyEventArgs) args).key == Key.enter)
                {
                    ++entered;
                    args.handled = true;
                }
            };
        }

        override @property bool isDefaultAction() const { return true; }
    }

    auto w = makeWindow();
    auto host = new TestContainer;
    auto first = new Action;
    auto second = new Action;
    host.children.add(first);
    host.children.add(second);
    w.window.content = host;

    void onlySecond(string why)
    {
        first.entered = second.entered = 0;
        w.window.clearFocusAsRoot(w.window.focusedElement);

        assert(w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false));
        assert(first.entered == 0 && second.entered == 1, why);

        foreach (press; 0 .. 2)
        {
            w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
            assert(w.window.focusedElement is second, why);
        }
    }

    first.enabled = false;
    onlySecond("disabled");
    first.enabled = true;

    first.visible = false;
    onlySecond("collapsed");
    first.visible = true;

    first.opacity = 0;
    onlySecond("transparent");
    first.opacity = 1;

    w.window.clearFocusAsRoot(second);
    w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(first.entered == 1, "and back in its turn");
}

unittest
{
    // An element may ask for the keyboard back as it loses it, and then it
    // keeps it: the one that was about to get it is refused.
    auto w = makeWindow();
    auto host = new TestContainer;
    auto first = new Element;
    auto second = new Element;
    first.focusable = true;
    second.focusable = true;
    host.children.add(first);
    host.children.add(second);
    w.window.content = host;

    first.focus();
    first.onLostFocus ~= (Element sender, RoutedEventArgs args) { first.focus(); };

    assert(!second.focus());
    assert(first.isFocused && !second.isFocused, "one element at a time");
    assert(w.window.focusedElement is first);
}

unittest
{
    // A window that is disabled as a whole hears nothing, and leaves the keys
    // to the platform.
    string[] log;
    auto p = makePair(&log);

    int heard;
    p.w.window.onKeyDown ~= (Element sender, RoutedEventArgs args) { ++heard; args.handled = true; };
    p.w.window.onMouseDown ~= (Element sender, RoutedEventArgs args) { ++heard; };

    p.input.onMouseMove(50, 50);
    p.w.window.enabled = false;
    assert(!p.left.isMouseOver && !p.w.window.isMouseOver);

    p.input.onMouseMove(60, 60);
    p.input.onMouseDown(MouseButton.left, 60, 60);
    p.input.onMouseUp(MouseButton.left, 60, 60);
    p.input.onTextInput("a");
    assert(!p.input.onKeyDown(Key.f4, ModifierKeys.alt, false));
    assert(!p.input.onKeyUp(Key.f4, ModifierKeys.alt));
    assert(heard == 0);

    p.w.window.enabled = true;
    assert(p.left.isMouseOver, "the pointer has been there all along");
    assert(p.input.onKeyDown(Key.f4, ModifierKeys.alt, false) && heard == 1);
}

unittest
{
    // Disabled by a handler of the very enter that is being told.  The rest of
    // the chain still hears a leave for every enter, and nobody is left lit.
    string[] log;
    auto p = makePair(&log);

    p.host.onMouseEnter ~= (Element sender, RoutedEventArgs args) { p.host.enabled = false; };

    p.input.onMouseMove(50, 50);

    assert(log == ["enter:host", "enter:left", "leave:left", "leave:host"]);
    assert(!p.host.isMouseOver && !p.left.isMouseOver && p.w.window.isMouseOver);
}

unittest
{
    // Two handlers that undo each other do not hang the program.
    string[] log;
    auto p = makePair(&log);

    p.left.onMouseEnter ~= (Element sender, RoutedEventArgs args) { p.left.enabled = false; };
    p.left.onMouseLeave ~= (Element sender, RoutedEventArgs args) { p.left.enabled = true; };

    p.input.onMouseMove(50, 50);
    assert(log.length < 10);
}

unittest
{
    // The element losing the keyboard may disable the one about to get it.
    string[] log;
    auto p = makePair(&log);

    p.left.onLostFocus ~= (Element sender, RoutedEventArgs args) { p.right.enabled = false; };

    p.left.focus();
    assert(!p.right.focus());
    assert(!p.right.isFocused && p.w.window.focusedElement is null);
}

unittest
{
    // The keyboard comes back with the window only to somebody who may have it.
    string[] log;
    auto p = makePair(&log);

    p.left.focus();
    p.input.onFocusChanged(false);
    p.left.enabled = false;
    p.input.onFocusChanged(true);
    assert(p.w.window.focusedElement is null && !p.left.isFocused);
}

unittest
{
    // An element that is taken out while it holds the mouse and the keyboard
    // lets go of both and hears so, although it was a panel further up that
    // was removed.  The mouse then goes to whoever is there.
    string[] log;
    auto p = makePair(&log);

    auto inside = new Zone("inside", &log);
    inside.focusable = true;
    p.left.children.add(inside);
    p.w.window.updateLayout();

    p.input.onMouseMove(50, 50);
    inside.focus();
    inside.captureMouse();
    assert(inside.isMouseCaptured && p.w.platform.mouseCaptured);

    inside.onMouseCaptureLost ~= (Element sender, RoutedEventArgs args) { log ~= "capture lost"; };
    inside.onLostFocus ~= (Element sender, RoutedEventArgs args) { log ~= "focus lost"; };

    log = null;
    p.host.children.remove(p.right);
    assert(log == [] && inside.isMouseCaptured && inside.isFocused, "somebody else's going");

    p.host.children.remove(p.left);
    assert(log == ["capture lost", "focus lost"]);
    assert(!inside.isMouseCaptured && !p.w.platform.mouseCaptured && !inside.isFocused);

    Element pressed;
    p.host.onMouseDown ~= (Element sender, RoutedEventArgs args) { pressed = args.source; };
    p.input.onMouseDown(MouseButton.left, 50, 50);
    assert(pressed is p.host);
}

unittest
{
    // The same for one that is no longer on the screen, whichever way it was
    // hidden and however far up.  Shown again, it may ask again.
    string[] log;
    auto p = makePair(&log);

    void hiddenBy(void delegate() hide, void delegate() show)
    {
        assert(p.left.focus());
        p.left.captureMouse();
        assert(p.left.isMouseCaptured);

        hide();
        assert(!p.left.isFocused && !p.left.isMouseCaptured && !p.w.platform.mouseCaptured);
        assert(!p.left.focus());
        p.left.captureMouse();
        assert(!p.left.isMouseCaptured);

        show();
        assert(!p.left.isFocused, "it does not come back by itself");
    }

    hiddenBy({ p.left.visible = false; }, { p.left.visible = true; });
    hiddenBy({ p.host.visible = false; }, { p.host.visible = true; });
    hiddenBy({ p.host.opacity = 0; }, { p.host.opacity = 1; });

    // Faded is not hidden, and neither is deaf to the mouse: something being
    // dragged turns that off to see what it is over.
    p.left.focus();
    p.left.captureMouse();
    p.left.opacity = 0.1;
    p.left.isHitTestVisible = false;
    assert(p.left.isFocused && p.left.isMouseCaptured);
}

unittest
{
    // A window that is gone takes the mouse and the keyboard with it, and
    // whoever had them hears so: nobody else will tell a held button.
    string[] log;
    auto p = makePair(&log);

    p.left.focus();
    p.left.captureMouse();
    p.w.window.close();
    assert(!p.left.isFocused && !p.left.isMouseCaptured);
}

unittest
{
    // The keyboard shows where it is when it got there by itself.  A click does
    // not have to be told where it was, and neither does a focus the program
    // sets on account of one.
    string[] log;
    auto p = makePair(&log);

    p.input.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(p.left.isFocused && p.left.isFocusVisible);

    p.input.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(!p.left.isFocusVisible && p.right.isFocused && p.right.isFocusVisible, "with the focus");

    p.input.onMouseDown(MouseButton.left, 50, 50);
    p.left.focus();
    assert(p.left.isFocused && !p.left.isFocusVisible);

    // Coming back from another application changes nothing about it, although
    // it was Alt+Tab that did it.
    p.input.onKeyDown(Key.unknown, ModifierKeys.alt, false);
    p.input.onFocusChanged(false);
    assert(!p.left.isFocused);
    p.input.onFocusChanged(true);
    assert(p.left.isFocused && !p.left.isFocusVisible);

    // A program that moves the focus on a key is followed.
    p.input.onKeyDown(Key.f4, ModifierKeys.none, false);
    p.right.focus();
    assert(p.right.isFocusVisible);
    p.input.onFocusChanged(false);
    assert(!p.right.isFocusVisible);
    p.input.onFocusChanged(true);
    assert(p.right.isFocusVisible);

    // Tab with nowhere else to go.
    p.input.onMouseDown(MouseButton.left, 50, 50);
    p.left.focus();
    p.right.enabled = false;
    p.input.onKeyDown(Key.tab, ModifierKeys.none, false);
    assert(p.left.isFocused && p.left.isFocusVisible);
}

unittest
{
    // The parts of a control and what is in it take part in all this like
    // anything else, by the place where they are shown.
    static class Stop : TestContainer
    {
        this() { focusable = true; }

        override @property bool isDefaultAction() const { return preferred; }

        bool preferred;
    }

    auto w = makeWindow();
    auto host = new TestContainer;
    auto frame = new TestFrame;
    auto before = new Stop;
    auto inside = new Stop;
    auto filling = new Stop;

    host.children.add(before);
    host.children.add(frame);
    frame.filling = filling;
    frame.column.children.insert(inside, 0);
    w.window.content = host;

    // It can have the keyboard before anything has been laid out, and keeps it
    // when the frame is built around it.
    assert(filling.focus());
    frame.build();
    w.window.updateLayout();
    assert(filling.isFocused);

    Element[] stops;
    foreach (press; 0 .. 3)
    {
        w.platform.host.onKeyDown(Key.tab, ModifierKeys.none, false);
        stops ~= w.window.focusedElement;
    }
    assert(stops == [before, inside, filling], "in the order they are seen");

    w.platform.host.onMouseMove(50, 50);
    foreach (element; [filling, frame.place, frame.column, frame, host])
        assert(element.isMouseOver);

    Element pressed;
    host.onMouseDown ~= (Element sender, RoutedEventArgs args) { pressed = args.source; };
    filling.isHitTestVisible = false;
    w.platform.host.onMouseDown(MouseButton.left, 50, 50);
    assert(pressed is frame, "where it was on the frame is the frame's business");
    filling.isHitTestVisible = true;

    // The button for an Enter is found inside as well.
    filling.preferred = true;
    before.focus();
    int entered;
    filling.onKeyDown ~= (Element sender, RoutedEventArgs args) { ++entered; args.handled = true; };
    w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(entered == 1);

    // One that is not shown any more is out of all that, although it still
    // belongs to the frame.
    filling.focus();
    frame.place.show(null);
    assert(filling.parent is frame && filling.root is w.window);
    assert(!filling.isFocused && w.window.focusedElement is null && !filling.focus());

    w.platform.host.onMouseMove(51, 50);
    assert(!filling.isMouseOver && frame.isMouseOver);

    w.platform.host.onKeyDown(Key.enter, ModifierKeys.none, false);
    assert(entered == 1);
}

unittest
{
    // The wheel goes to what is under the mouse and up from there, whoever has
    // the keyboard, and to whoever holds the mouse if somebody does.
    string[] log;

    auto w = makeWindow();
    auto host = new Zone("host", &log, Rect(0, 0, 200, 100));
    auto left = new Zone("left", &log, Rect(0, 0, 100, 100));
    auto right = new Zone("right", &log, Rect(100, 0, 100, 100));
    host.children.add(left);
    host.children.add(right);
    w.window.content = host;
    w.window.updateLayout();

    Element source;
    MouseWheelEventArgs seen;

    host.onMouseWheel ~= (Element sender, RoutedEventArgs args) {
        source = args.source;
        seen = cast(MouseWheelEventArgs) args;
    };

    w.platform.host.onMouseWheel(0, 0.25, ModifierKeys.shift, 150, 20);
    assert(source is right);
    assert(seen.deltaX == 0 && seen.deltaY == 0.25f && seen.modifiers == ModifierKeys.shift);
    assert(seen.getPosition(right) == Point(50, 20) && seen.button == MouseButton.none);

    left.captureMouse();
    w.platform.host.onMouseWheel(-1, 0, ModifierKeys.none, 150, 20);
    assert(source is left && seen.deltaX == -1);
    left.releaseMouseCapture();

    right.enabled = false;
    w.platform.host.onMouseWheel(0, 1, ModifierKeys.none, 150, 20);
    assert(source is host, "a disabled one is not asked, and what it is in is");
}

unittest
{
    // What moves under a mouse that stands still is told of the mouse.
    withDispatcher((shared(Dispatcher) d, ManualEventLoop loop) {
        string[] log;

        auto w = makeWindow();
        auto host = new TestContainer;
        auto first = new Zone("first", &log, Rect(0, 0, 100, 50));
        auto second = new Zone("second", &log, Rect(0, 50, 100, 50));
        host.children.add(first);
        host.children.add(second);
        w.window.content = host;
        runQueued(d);

        w.platform.host.onMouseMove(20, 30);
        assert(log == ["enter:first"]);

        log = null;
        host.margin = Thickness(0, -50, 0, 0);
        w.window.updateLayout();
        assert(log.length == 0, "not in the middle of the pass");
        runQueued(d);
        assert(log == ["leave:first", "enter:second"]);
        assert(second.isMouseOver && !first.isMouseOver);

        // It is gone, and the mouse is on what was behind it.
        log = null;
        host.children.remove(second);
        runQueued(d);
        assert(log == ["leave:second"] && host.isMouseOver);

        // Something comes to the place where it is.
        log = null;
        host.children.add(second);
        runQueued(d);
        assert(log == ["enter:second"]);

        // Nothing is looked up for a change somewhere else, or once the mouse is
        // not in the window any more.
        log = null;
        first.width = 60;
        w.window.updateLayout();
        assert(!w.window._lookingUnderMouse);

        host.margin = Thickness(0);
        w.window.updateLayout();
        assert(w.window._lookingUnderMouse);
        w.platform.host.onMouseLeave();
        assert(log == ["leave:second"]);
        runQueued(d);
        assert(log == ["leave:second"] && !first.isMouseOver);

        // Nor in a window that has been closed since.
        w.platform.host.onMouseMove(20, 30);
        host.margin = Thickness(0, -50, 0, 0);
        w.window.updateLayout();
        log = null;
        w.window.close();
        runQueued(d);
        assert(log.length == 0);
    });
}

version (Windows) unittest
{
    // What Windows says of the wheel: parts of a notch, down for towards the user,
    // and a place on the screen that may well be left of it.
    import core.sys.windows.windows;

    auto window = new Window;
    scope (exit) window.close();

    auto handle = cast(HWND) window.platformWindow.nativeHandle;
    SetWindowPos(handle, null, -500, -300, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);

    MouseWheelEventArgs seen;
    window.onMouseWheel ~= (Element sender, RoutedEventArgs args) {
        seen = cast(MouseWheelEventArgs) args;
    };

    void turn(UINT message, short amount)
    {
        auto at = POINT(30, 40);
        ClientToScreen(handle, &at);
        assert(at.x < 0 && at.y < 0);

        SendMessageW(handle, message, MAKEWPARAM(0, amount),
                     MAKELPARAM(cast(ushort) at.x, cast(ushort) at.y));
    }

    turn(WM_MOUSEWHEEL, -30);
    assert(seen.deltaX == 0 && seen.deltaY == 0.25f);
    assert(seen.x == 30 && seen.y == 40);

    turn(WM_MOUSEWHEEL, 240);
    assert(seen.deltaY == -2);

    turn(WM_MOUSEHWHEEL, 120);
    assert(seen.deltaX == 1 && seen.deltaY == 0);
}
