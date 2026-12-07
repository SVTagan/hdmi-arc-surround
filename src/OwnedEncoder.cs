// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace HdmiArcSurround
{
    // One owned child; never attaches to or terminates a process selected by name.
    public sealed class OwnedEncoder : IDisposable
    {
        private IntPtr process, job;
        private uint pid;
        private const uint WaitTimeout = 258;
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        private struct StartupInfo {
            public uint cb;
            public string reserved, desktop, title;
            public uint x,y,xSize,ySize,xChars,yChars,fill,flags;
            public ushort show, reserved2;
            public IntPtr reservedPtr, input, output, error;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessInfo { public IntPtr process, thread; public uint pid, tid; }
        [StructLayout(LayoutKind.Sequential)]
        private struct BasicLimit {
            public long processTime, jobTime;
            public uint flags;
            public UIntPtr minWorking, maxWorking;
            public uint activeLimit;
            public UIntPtr affinity;
            public uint priority, scheduling;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct IoCounters { public ulong read, write, other, readBytes, writeBytes, otherBytes; }
        [StructLayout(LayoutKind.Sequential)]
        private struct ExtendedLimit {
            public BasicLimit basic;
            public IoCounters io;
            public UIntPtr processMemory, jobMemory, peakProcess, peakJob;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        private static extern bool CreateProcessW(string app,StringBuilder cmd,IntPtr pa,IntPtr ta,
            bool inherit,uint flags,IntPtr env,string cwd,ref StartupInfo si,out ProcessInfo pi);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        private static extern IntPtr CreateJobObjectW(IntPtr attributes,string name);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool SetInformationJobObject(IntPtr job,int type,ref ExtendedLimit limit,uint length);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern uint WaitForSingleObject(IntPtr handle,uint ms);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool TerminateProcess(IntPtr process,uint code);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool GetExitCodeProcess(IntPtr process,out uint code);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool FreeConsole();
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool AttachConsole(uint pid);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern uint GetConsoleProcessList([Out] uint[] ids,uint count);
        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentProcessId();
        private delegate bool ControlHandler(uint kind);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool SetConsoleCtrlHandler(ControlHandler handler,bool add);
        [DllImport("kernel32.dll",SetLastError=true)]
        private static extern bool GenerateConsoleCtrlEvent(uint kind,uint group);
        private static readonly ControlHandler IgnoreBreak = delegate(uint kind) { return kind == 0 || kind == 1; };

        public bool Running {
            get {
                if (process == IntPtr.Zero) return false;
                uint r=WaitForSingleObject(process,0);
                if (r==0) return false;
                if (r==WaitTimeout) return true;
                throw new Win32Exception(Marshal.GetLastWin32Error());
            }
        }
        public uint ExitCode {
            get {
                uint code;
                if (process==IntPtr.Zero || !GetExitCodeProcess(process,out code))
                    throw new InvalidOperationException("No owned process exit code.");
                return code;
            }
        }
        public static OwnedEncoder Start(string directory)
        {
            string full=Path.GetFullPath(directory);
            string exe=Path.Combine(full,"engine.exe");
            if (!File.Exists(exe) || exe.IndexOf('"')>=0) throw new ArgumentException("Invalid encoder path.");
            var owned=new OwnedEncoder();
            ProcessInfo pi=new ProcessInfo();
            try {
                owned.job=CreateJobObjectW(IntPtr.Zero,null);
                if (owned.job==IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
                var limit=new ExtendedLimit();
                limit.basic.flags=0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
                if (!SetInformationJobObject(owned.job,9,ref limit,(uint)Marshal.SizeOf(typeof(ExtendedLimit))))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                var si=new StartupInfo();
                si.cb=(uint)Marshal.SizeOf(typeof(StartupInfo));
                si.flags=1; // STARTF_USESHOWWINDOW
                si.show=0; // SW_HIDE
                // New dedicated console, initially suspended until assigned to our job.
                var cmd=new StringBuilder("\""+exe+"\" --config hdmi-arc-surround.conf --hidden --log ..\\encoder.log");
                if (!CreateProcessW(exe,cmd,IntPtr.Zero,IntPtr.Zero,false,0x14,IntPtr.Zero,full,ref si,out pi))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                owned.process=pi.process; owned.pid=pi.pid;
                if (!AssignProcessToJobObject(owned.job,owned.process))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (ResumeThread(pi.thread)==0xffffffff)
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                return owned;
            } catch {
                if (owned.process!=IntPtr.Zero) TerminateProcess(owned.process,1);
                owned.Dispose();
                throw;
            } finally { if(pi.thread!=IntPtr.Zero) CloseHandle(pi.thread); }
        }
        public bool StopGracefully(uint timeoutMs)
        {
            if (!Running) return true;
            // Detach the hidden PowerShell console. Only signal a console
            // proven to contain exactly our child and this caller.
            FreeConsole();
            if (!AttachConsole(pid)) return !Running;
            try {
                if (!SetConsoleCtrlHandler(IgnoreBreak,true)) return false;
                uint[] ids=new uint[3];
                uint n=GetConsoleProcessList(ids,(uint)ids.Length);
                uint self=GetCurrentProcessId();
                if (n!=2 || !((ids[0]==pid && ids[1]==self)||(ids[1]==pid && ids[0]==self))) return false;
                if (!Running) return true;
                if (!GenerateConsoleCtrlEvent(1,0)) return false; // CTRL_BREAK_EVENT
                return WaitForSingleObject(process,timeoutMs)==0;
            } finally { FreeConsole(); }
        }
        public bool ForceStop(uint timeoutMs)
        {
            if (!Running) return true;
            if (!TerminateProcess(process,1)) return !Running;
            return WaitForSingleObject(process,timeoutMs)==0;
        }
        public void Dispose()
        {
            // Closing the job is the fail-safe if our tray itself terminates.
            if (job!=IntPtr.Zero) { CloseHandle(job); job=IntPtr.Zero; }
            if (process!=IntPtr.Zero) { CloseHandle(process); process=IntPtr.Zero; }
            GC.SuppressFinalize(this);
        }
        ~OwnedEncoder() { Dispose(); }
    }
}
