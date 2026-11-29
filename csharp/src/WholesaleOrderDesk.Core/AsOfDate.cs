using System.Globalization;

namespace WholesaleOrderDesk.Core;

public static class AsOfDate
{
    /// <summary>Accepts exactly YYYY-MM-DD with ASCII digits and a real Gregorian date (year 1-9999).</summary>
    public static bool TryParse(string? text, out DateOnly date)
    {
        date = default;
        if (text is null || text.Length != 10 || text[4] != '-' || text[7] != '-') return false;
        for (var i = 0; i < 10; i++)
        {
            if (i == 4 || i == 7) continue;
            if (text[i] < '0' || text[i] > '9') return false;
        }
        return DateOnly.TryParseExact(text, "yyyy-MM-dd", CultureInfo.InvariantCulture,
            DateTimeStyles.None, out date);
    }

    /// <summary>The UTC calendar date (Ruling P1).</summary>
    public static DateOnly TodayUtc() => DateOnly.FromDateTime(DateTime.UtcNow);
}
