// Plays the part of a test program in test.ps1 and says what it can reach.
using System;
using System.Diagnostics;
using System.IO;
using System.Net.Sockets;
using System.Security.Principal;
using System.Threading;

static class Probe {
    static string Try(Action action) {
        try { action(); return "yes"; } catch (Exception failure) { return "no, " + failure.GetType().Name; }
    }

    static int Main(string[] arguments) {
        if (arguments[0] == "wait") { Thread.Sleep(300000); return 0; }
        if (arguments[0] == "leave") {
            Process.Start(new ProcessStartInfo("probe.exe", "wait") { UseShellExecute = false });
            Console.WriteLine("left one behind");
            return 0;
        }
        Console.WriteLine("account: " + WindowsIdentity.GetCurrent().Name.Split('\\')[1]);
        var groups = new WindowsPrincipal(WindowsIdentity.GetCurrent());
        Console.WriteLine("administrator: " + (groups.IsInRole(WindowsBuiltInRole.Administrator) ? "yes" : "no"));
        Console.WriteLine("writes beside itself: " + Try(() => File.WriteAllText("own.txt", "x")));
        foreach (string path in arguments[0].Split('|'))
            Console.WriteLine("reads " + Path.GetFileName(path) + ": " + Try(() => File.ReadAllText(path)));
        Console.WriteLine("writes to the folder: " + Try(() => File.WriteAllText("..\\..\\run.ps1", "x")));
        Console.WriteLine("network: " + Try(() => {
            using (var client = new TcpClient()) client.Connect(arguments[1], 443);
        }));
        Console.WriteLine("private setting: " + (Environment.GetEnvironmentVariable("NULL9_PRIVATE") ?? "no"));
        Console.WriteLine("computer: " + Environment.MachineName);
        return 7;
    }
}
