namespace WholesaleOrderDesk.Core;

public static class OrderTotal
{
    /// <summary>
    /// Parses the order total (1-9 ASCII digits, optional point with 1-2 ASCII digits) into cents.
    /// Zero is rejected.
    /// </summary>
    public static bool TryParse(string? text, out long cents)
    {
        cents = 0;
        if (string.IsNullOrEmpty(text)) return false;

        var dot = text.IndexOf('.');
        var whole = dot < 0 ? text : text[..dot];
        var frac = dot < 0 ? "" : text[(dot + 1)..];

        if (whole.Length is < 1 or > 9) return false;
        if (dot >= 0 && frac.Length is < 1 or > 2) return false;
        if (!AllAsciiDigits(whole) || !AllAsciiDigits(frac)) return false;

        long value = 0;
        foreach (var c in whole) value = value * 10 + (c - '0');
        value *= 100;
        if (frac.Length == 1) value += (frac[0] - '0') * 10;
        else if (frac.Length == 2) value += (frac[0] - '0') * 10 + (frac[1] - '0');

        if (value <= 0) return false;
        cents = value;
        return true;
    }

    private static bool AllAsciiDigits(string s)
    {
        foreach (var c in s)
            if (c is not (>= '0' and <= '9')) return false;
        return true;
    }
}
