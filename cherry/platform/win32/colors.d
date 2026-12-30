module cherry.platform.win32.colors;

version (Windows):

import core.sys.windows.windows;

import cherry.platform.colors;
import cherry.platform.render : Color;

pragma(lib, "user32");
pragma(lib, "advapi32");

// druntime has it only for programs that ask for a newer Windows than it takes for
// granted.
private extern (Windows) LONG RegGetValueW(HKEY key, LPCWSTR subKey, LPCWSTR value, DWORD flags,
                                           DWORD* type, void* data, DWORD* size) nothrow @nogc;

private enum DWORD RRF_RT_REG_BINARY_ = 0x8;
private enum DWORD RRF_RT_REG_DWORD_ = 0x10;

/**
 * What the user has set under Personalisation and Accessibility.
 *
 * The seven classic colours have a function of their own.  Dark windows and the
 * shades of the accent colour are only to be had from WinRT and from the registry
 * keys that it reads; this takes the keys, which need no COM.  One that is missing
 * leaves the colour as it is on a system nobody has changed.
 */
SystemColors systemColors() nothrow
{
    SystemColors colors;

    HIGHCONTRASTW contrast;
    contrast.cbSize = HIGHCONTRASTW.sizeof;

    if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, contrast.cbSize, &contrast, 0))
        colors.isContrast = (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0;

    DWORD isLight;
    DWORD size = isLight.sizeof;

    if (RegGetValueW(HKEY_CURRENT_USER,
                     `Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`w.ptr,
                     "AppsUseLightTheme"w.ptr, RRF_RT_REG_DWORD_, null, &isLight, &size) == ERROR_SUCCESS)
    {
        colors.isDark = isLight == 0;
    }

    // Eight colours of four bytes: three lighter shades, the lightest first, the
    // colour itself, three darker ones, and one that has nothing to do with it.
    ubyte[32] shades;
    size = shades.sizeof;

    if (RegGetValueW(HKEY_CURRENT_USER,
                     `Software\Microsoft\Windows\CurrentVersion\Explorer\Accent`w.ptr,
                     "AccentPalette"w.ptr, RRF_RT_REG_BINARY_, null, shades.ptr, &size) == ERROR_SUCCESS
        && size == shades.sizeof)
    {
        Color shade(size_t index)
        {
            return colorOf(shades[index * 4], shades[index * 4 + 1], shades[index * 4 + 2]);
        }

        colors.accentOnDark = shade(1);
        colors.accent = shade(3);
        colors.accentOnLight = shade(4);
    }

    colors.window = classic(COLOR_WINDOW);
    colors.windowText = classic(COLOR_WINDOWTEXT);
    colors.button = classic(COLOR_BTNFACE);
    colors.buttonText = classic(COLOR_BTNTEXT);
    colors.highlight = classic(COLOR_HIGHLIGHT);
    colors.highlightText = classic(COLOR_HIGHLIGHTTEXT);
    colors.grayText = classic(COLOR_GRAYTEXT);

    return colors;
}

private:

Color classic(int index) nothrow @nogc
{
    immutable color = GetSysColor(index);
    return colorOf(color & 0xff, (color >> 8) & 0xff, (color >> 16) & 0xff);
}

Color colorOf(uint r, uint g, uint b) pure nothrow @nogc
{
    return Color.rgb(r / 255.0f, g / 255.0f, b / 255.0f);
}
