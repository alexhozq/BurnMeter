// CLI stand-in for explicitly requested offline protocol checks. No credentials or network.
using System;

public class Fixture
{
    public static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "usage" && args[1] == "--json")
        {
            Console.WriteLine(@"{""command"":{""data"":{""groups"":[{""buckets"":[{""id"":""gemini-5h"",""remaining_fraction"":0.37}]}]}}}");
            return 0;
        }

        if (args.Length != 1 || args[0] != "app-server")
            return 1;
        if (!(Console.ReadLine() ?? "").Contains("\"initialize\""))
            return 2;
        Console.WriteLine(@"{""id"":1,""result"":{}}");
        if (!(Console.ReadLine() ?? "").Contains("\"initialized\""))
            return 3;
        if (!(Console.ReadLine() ?? "").Contains("\"account/rateLimits/read\""))
            return 4;
        Console.WriteLine(@"{""id"":2,""result"":{""rateLimits"":{""limitId"":""codex"",""primary"":{""windowDurationMins"":300,""usedPercent"":28}}}}");
        return Console.ReadLine() == null ? 0 : 5;
    }
}
