// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
using System;
using System.IO;
using System.Diagnostics;
using System.Windows.Forms;

namespace HdmiArcSurround
{
    internal static class TrayLauncher
    {
        [STAThread]
        private static int Main()
        {
            try {
                string root=AppDomain.CurrentDomain.BaseDirectory;
                string pending=Path.Combine(root,".update-transaction");
                if (Directory.Exists(pending) || File.Exists(pending))
                    throw new InvalidOperationException("Update recovery required. Run Recover-Update.bat.");
                string ps=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
                string script=Path.Combine(root,@"tools\Start-Local.ps1");
                if (!File.Exists(script)) throw new FileNotFoundException("Start-Local.ps1",script);
                var info=new ProcessStartInfo(ps,"-NoProfile -ExecutionPolicy Bypass -STA -File \""+script+"\"");
                info.WorkingDirectory=root;
                info.UseShellExecute=false;
                info.CreateNoWindow=true;
                using (var child=Process.Start(info)) {
                    if (child==null) throw new InvalidOperationException("PowerShell did not start.");
                }
                return 0;
            } catch (Exception ex) {
                MessageBox.Show(ex.Message,"HDMI ARC Surround",MessageBoxButtons.OK,MessageBoxIcon.Error);
                return 1;
            }
        }
    }
}
