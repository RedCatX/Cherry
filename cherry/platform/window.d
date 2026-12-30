module cherry.platform.window;

import cherry.platform.render : Rect, Region;

/**
 * Why the desktop session is ending.
 */
enum SessionEndReason
{
    /// The user is logging off.
    logoff,
    /// The machine is shutting down or restarting.
    shutdown,
    /// The platform did not say, or said something we do not model.
    unknown
}

/**
 * Normalized mouse button identity shared by every platform backend.
 */
enum MouseButton
{
    none,
    left,
    middle,
    right
}

/**
 * A key, named by **where it is** rather than by what it types.
 *
 * That distinction is the whole design.  `Key.a` is the key a US layout has an
 * A on, and it stays `Key.a` on a French keyboard where it types Q -- because
 * what a shortcut wants to know is which key was struck, and what an editor
 * wants to know is what was typed.  The second question is answered by
 * onTextInput, which arrives after the layout, the modifiers and any dead keys
 * have all had their say.  Anything that reads a character out of a Key is
 * asking the wrong one of the two.
 *
 * The OEM members are named after the US layout for want of a better name, and
 * mean nothing but a position anywhere else.
 *
 * A backend reports `unknown` for a key it does not model rather than
 * inventing one, so a handler can tell "a key we have no name for" from any
 * particular key.
 *
 * Left and right modifiers are not told apart: Windows does not distinguish
 * them without being asked, and nothing needs it yet.
 */
enum Key
{
    unknown,

    a, b, c, d, e, f, g, h, i, j, k, l, m,
    n, o, p, q, r, s, t, u, v, w, x, y, z,

    /// The digit row, above the letters.
    d0, d1, d2, d3, d4, d5, d6, d7, d8, d9,

    /// The numeric keypad, which is a different set of keys entirely.
    numPad0, numPad1, numPad2, numPad3, numPad4,
    numPad5, numPad6, numPad7, numPad8, numPad9,
    multiply, add, subtract, decimal, divide,

    f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12,
    f13, f14, f15, f16, f17, f18, f19, f20, f21, f22, f23, f24,

    back, tab, enter, escape, space,
    pageUp, pageDown, end, home,
    left, up, right, down,
    insert,
    /// Trailing underscore because `delete` is a reserved word in D.
    delete_,

    capsLock, numLock, scrollLock, printScreen, pause,

    shift, control, alt,
    leftWindows, rightWindows, apps,

    oemSemicolon, oemPlus, oemComma, oemMinus, oemPeriod, oemQuestion,
    oemTilde, oemOpenBrackets, oemPipe, oemCloseBrackets, oemQuotes,
    oemBackslash
}

/**
 * Which of the modifier keys were held when something happened.
 *
 * A bit field, because they combine: `(modifiers & ModifierKeys.control) != 0`
 * is the question to ask, and testing for equality against a single member is
 * the mistake -- Ctrl+Shift+S is not Ctrl+S with something extra to ignore.
 */
enum ModifierKeys
{
    none    = 0,
    shift   = 1,
    control = 2,
    alt     = 4,
    windows = 8
}

/**
 * How a key repeats while it is held down, which people set to suit their
 * hands: how long until the first repeat and how long between two of them, both
 * in milliseconds.
 */
struct KeyRepeat
{
    /// What Windows starts out with.
    int delay = 500;
    /// ditto
    int interval = 33;
}

/**
 * How far one notch of a mouse wheel scrolls: so many lines down, or so many
 * characters to the side.
 */
struct WheelStep
{
    /// What stands for as much as is seen at once.
    enum page = uint.max;

    /// What Windows starts out with.
    uint lines = 3;
    /// ditto
    uint chars = 3;
}

/**
 * Receives normalized notifications from a platform window.  Implemented by
 * the framework's Window; platform code is a dumb driver that only reports
 * what happened -- all policy (closing behavior, routing, hit-testing)
 * lives above this interface.
 */
interface PlatformWindowHost
{
    /// The user asked to close the window (e.g. the X button).  The host
    /// decides whether to actually close.
    void onCloseRequested();

    /// The native window has been destroyed.
    void onDestroyed();

    /// The client area changed size.
    void onResized(int width, int height);

    /// The platform asks for a part of the window content to be redrawn.
    void onPaintRequested(Region region);

   /**
    * The application this window belongs to gained or lost the foreground.
    *
    * Every top-level window of the application is told, so a host that
    * cares about the application as a whole should either listen through
    * one window or collapse the repeats itself.
    */
    void onActivationChanged(bool active);

   /**
    * The session is ending; returning false asks the platform to stop it.
    *
    * Asked of every top-level window, and any refusal is enough to stop the
    * session, so a window whose host does not care should simply agree.
    */
    bool onSessionEnding(SessionEndReason reason);

    /// Mouse input in client coordinates.
    void onMouseDown(MouseButton button, int x, int y);
    /// ditto
    void onMouseUp(MouseButton button, int x, int y);
    /// ditto
    void onMouseMove(int x, int y);

   /**
    * The wheel was turned, or two fingers were moved over a touchpad.
    *
    * How far is counted in notches of a wheel, to the right and down.  They need
    * not be whole ones: a touchpad and a smooth wheel report many small parts.
    */
    void onMouseWheel(float right, float down, ModifierKeys modifiers, int x, int y);

   /**
    * The window no longer has the pointer, whether it gave it up or something
    * took it.
    *
    * The platform takes capture away on its own for reasons the host cannot
    * see -- another window is shown, the task switcher opens, a menu comes up,
    * anything at all calls ReleaseCapture.  So this is the only trustworthy end
    * of a capture, and a host that undid its own state on the button release
    * alone would be left holding a pressed button after an Alt+Tab.
    */
    void onMouseCaptureLost();

   /**
    * The pointer left the client area, and no position comes with it because
    * there is none to give -- it is somewhere else now.
    *
    * Without this the host cannot tell "the pointer stopped moving" from "the
    * pointer went away", and whatever it was over would stay over for good.  A
    * platform that cannot detect this must simply never call it; the host is
    * then no worse off than it would be with no notification at all.
    */
    void onMouseLeave();

   /**
    * A key went down or came back up.  Returning true says the host dealt with
    * it and the platform should leave it alone.
    *
    * The answer is not politeness.  Some keys mean something to the window
    * manager as well as to the application -- Alt+F4 closes, F10 reaches for
    * the menu -- and a backend that swallowed every key would take those away
    * from the user.  So a backend passes on what the host did not claim, and
    * this return value is the shape of the claim.  A host with nothing to say
    * returns false.
    *
    * isRepeat marks the ones the auto-repeat produced rather than the user.
    */
    bool onKeyDown(Key key, ModifierKeys modifiers, bool isRepeat);

    /// ditto
    bool onKeyUp(Key key, ModifierKeys modifiers);

   /**
    * Text was typed -- the result of the keys, the layout, the modifiers and
    * any dead keys, rather than the keys themselves.
    *
    * This and onKeyDown answer different questions and neither substitutes for
    * the other: a shortcut is Ctrl+S wherever S happens to sit, and a character
    * is whatever the keyboard produced, which may take several keys to type and
    * may come from no key at all when an input method is in the way.
    *
    * The string is whole.  A backend receiving text a fragment at a time -- as
    * Windows does, one UTF-16 code unit per message -- puts the pieces together
    * before calling this, so a host never sees half a character.
    */
    void onTextInput(string text);

   /**
    * This window gained or lost the keyboard.
    *
    * Not onActivationChanged, which is about the application as a whole: this
    * is about which window of it the typing goes to.  A host uses it to stop
    * showing a focused element as focused, since a window that is not taking
    * keys has nothing focused in any sense the user can act on.
    */
    void onFocusChanged(bool focused);

   /**
    * The user may have changed the colours of the system: see systemColors, which
    * has the new ones by now.
    *
    * May have, because a platform need not know what a change of the settings was
    * about.  Every window is told, and a host compares.
    */
    void onSystemColorsChanged();
}

/**
 * A native top-level window surface -- the platform seam for Window.
 * Implementations must be created and used on the thread that runs the
 * dispatcher's event loop.
 */
interface PlatformWindow
{
    /// Makes the window visible / hides it.
    void show();
    /// ditto
    void hide();

    /// Destroys the native window; onDestroyed is reported to the host.
    void close();

    /// Sets the window caption.
    void setTitle(string title);

    /// Requests a client-area size.
    void setClientSize(int width, int height);

   /**
    * Whether what the platform draws of the window itself, which is its title bar
    * and what is seen before the first frame, is to go with dark contents.  Not so
    * until it is asked for.
    */
    void setDark(bool dark);

   /**
    * Asks the platform to schedule a repaint of the whole client area
    * (onPaintRequested follows).
    *
    * Kept alongside the region form because "all of it" is not something the
    * framework can name as a rectangle: the window's own Width and Height are
    * what it asked for, which the platform may not yet have granted.
    */
    void invalidate();

   /**
    * Asks for a repaint of one region, in the same device-independent
    * coordinates the drawing model uses.
    *
    * The region is a lower bound on what will be repainted and never an upper
    * one: a platform may repaint more, and one that cannot express regions at
    * all answers this by invalidating everything.  An empty region asks for
    * nothing and must be honoured as such.
    */
    void invalidate(Rect region);

   /**
    * Sends every mouse message to this window until the capture is given up,
    * wherever the pointer goes.
    *
    * What makes a button survive being pressed, dragged off and released
    * somewhere else: without it the release lands on whatever is under the
    * pointer and the button never learns it is no longer pressed.
    *
    * Releasing is asking, not telling: the platform may already have taken it
    * away, and either way onMouseCaptureLost is what says it is over.
    */
    void captureMouse();

    /// ditto
    void releaseMouseCapture();

    @property int clientWidth();
    @property int clientHeight();

    /// The native handle (HWND on Windows) for future rendering backends.
    @property void* nativeHandle();
}
