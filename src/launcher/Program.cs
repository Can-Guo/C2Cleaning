using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("C2Cleaning")]
[assembly: AssemblyDescription("Lightweight Windows C-drive cleanup tool with HTML UI")]
[assembly: AssemblyCompany("Can-Guo")]
[assembly: AssemblyProduct("C2Cleaning")]
[assembly: AssemblyCopyright("Copyright (c) 2026 Can-Guo")]
[assembly: AssemblyVersion("1.2.0.0")]
[assembly: AssemblyFileVersion("1.2.0.0")]

namespace C2CleaningLauncher
{
    internal static class Program
    {
        private const string AppVersion = "1.2.0";
        private const string ResourceName = "C2Cleaning.payload.zip";

        [STAThread]
        private static int Main(string[] args)
        {
            bool cliMode = false;
            bool forceReinstall = false;
            bool extractOnly = false;
            string customTarget = null;

            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].Trim();
                if (a.Equals("--version", StringComparison.OrdinalIgnoreCase) || a.Equals("-v", StringComparison.OrdinalIgnoreCase))
                {
                    MessageBox.Show("C2Cleaning v" + AppVersion + "\nhttps://github.com/Can-Guo/C2Cleaning", "C2Cleaning", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 0;
                }
                if (a.Equals("--cli", StringComparison.OrdinalIgnoreCase))
                {
                    cliMode = true;
                }
                else if (a.Equals("--reinstall", StringComparison.OrdinalIgnoreCase))
                {
                    forceReinstall = true;
                }
                else if (a.Equals("--extract-only", StringComparison.OrdinalIgnoreCase))
                {
                    extractOnly = true;
                }
                else if (a.Equals("--extract-to", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    customTarget = args[++i];
                    extractOnly = true;
                    forceReinstall = true;
                }
            }

            try
            {
                string baseDir = string.IsNullOrWhiteSpace(customTarget)
                    ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "C2Cleaning")
                    : Path.GetFullPath(customTarget);

                ExtractPayloadIfNeeded(baseDir, forceReinstall);

                if (extractOnly)
                {
                    return 0;
                }

                string scriptRel = cliMode ? @"scripts\start-cleanup.ps1" : @"scripts\start-ui.ps1";
                string scriptPath = Path.Combine(baseDir, scriptRel);
                if (!File.Exists(scriptPath))
                {
                    MessageBox.Show("未找到启动脚本：\n" + scriptPath, "C2Cleaning 启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    return 2;
                }

                string psExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
                var psi = new ProcessStartInfo
                {
                    FileName = psExe,
                    Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + scriptPath + "\"",
                    WorkingDirectory = baseDir,
                    UseShellExecute = true,
                    WindowStyle = ProcessWindowStyle.Normal
                };
                Process.Start(psi);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show("启动失败：\n" + ex.Message, "C2Cleaning", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        private static void ExtractPayloadIfNeeded(string targetDir, bool force)
        {
            Directory.CreateDirectory(targetDir);
            string versionMarker = Path.Combine(targetDir, ".app-version");
            string currentVer = File.Exists(versionMarker) ? File.ReadAllText(versionMarker).Trim() : "";

            bool needsExtract = force ||
                                !string.Equals(currentVer, AppVersion, StringComparison.OrdinalIgnoreCase) ||
                                !File.Exists(Path.Combine(targetDir, @"scripts\start-ui.ps1")) ||
                                !File.Exists(Path.Combine(targetDir, @"src\ui\dashboard.html"));

            if (!needsExtract)
            {
                return;
            }

            string fullTargetRoot = Path.GetFullPath(targetDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
            Assembly asm = Assembly.GetExecutingAssembly();
            using (Stream stream = asm.GetManifestResourceStream(ResourceName))
            {
                if (stream == null)
                {
                    throw new InvalidOperationException("内置资源包缺失：" + ResourceName);
                }

                using (var archive = new ZipArchive(stream, ZipArchiveMode.Read))
                {
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        string relPath = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                        if (string.IsNullOrEmpty(relPath) || relPath.EndsWith(Path.DirectorySeparatorChar.ToString()))
                        {
                            continue;
                        }

                        string destPath = Path.GetFullPath(Path.Combine(targetDir, relPath));
                        if (!destPath.StartsWith(fullTargetRoot, StringComparison.OrdinalIgnoreCase))
                        {
                            throw new InvalidOperationException("非法归档路径：" + entry.FullName);
                        }

                        // Preserve user's existing config.json, logs/, and history/ on upgrades
                        string normRel = relPath.ToLowerInvariant();
                        if (normRel == "config.json" && File.Exists(destPath))
                        {
                            continue;
                        }
                        if ((normRel.StartsWith("logs\\") || normRel.StartsWith("history\\")) && File.Exists(destPath))
                        {
                            continue;
                        }

                        string destDir = Path.GetDirectoryName(destPath);
                        if (!string.IsNullOrEmpty(destDir))
                        {
                            Directory.CreateDirectory(destDir);
                        }

                        entry.ExtractToFile(destPath, true);
                    }
                }
            }

            Directory.CreateDirectory(Path.Combine(targetDir, "logs"));
            Directory.CreateDirectory(Path.Combine(targetDir, "history"));
            File.WriteAllText(versionMarker, AppVersion);
        }
    }
}
