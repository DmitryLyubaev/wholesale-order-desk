using System.Globalization;
using System.Text;

namespace WholesaleOrderDesk.Core;

public static class Money
{
    /// <summary>Formats cents as $1,234.56 or -$200.00, independent of the machine locale.</summary>
    public static string Format(long cents)
    {
        var negative = cents < 0;
        // Negate via unsigned arithmetic so long.MinValue does not overflow.
        var abs = negative ? unchecked((ulong)(-(cents + 1)) + 1UL) : (ulong)cents;
        var dollars = (abs / 100).ToString(CultureInfo.InvariantCulture);
        var rest = abs % 100;

        var sb = new StringBuilder();
        if (negative) sb.Append('-');
        sb.Append('$');
        for (var i = 0; i < dollars.Length; i++)
        {
            if (i > 0 && (dollars.Length - i) % 3 == 0) sb.Append(',');
            sb.Append(dollars[i]);
        }
        sb.Append('.');
        sb.Append(rest.ToString("00", CultureInfo.InvariantCulture));
        return sb.ToString();
    }
}
