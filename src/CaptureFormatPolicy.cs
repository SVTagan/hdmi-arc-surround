// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
// Experimental, undocumented IPolicyConfig ABI. Format and guarded speaker-property experiment.
// Reference: https://docs.lizardbyte.dev/projects/sunshine/master/PolicyConfig_8h_source.html
using System;
using System.Runtime.InteropServices;

namespace HdmiArcSurround
{
    [ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFormatPolicy
    {
        [PreserveSig] int GetMixFormat([MarshalAs(UnmanagedType.LPWStr)] string id, out IntPtr format);
        [PreserveSig] int GetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, int defaultFormat, out IntPtr format);
        [PreserveSig] int ResetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id);
        [PreserveSig] int SetDeviceFormat([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr deviceFormat, IntPtr mixFormat);
        [PreserveSig] int GetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, int defaultPeriod, out long period, out long minimum);
        [PreserveSig] int SetProcessingPeriod([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr period);
        [PreserveSig] int GetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        [PreserveSig] int SetShareMode([MarshalAs(UnmanagedType.LPWStr)] string id, IntPtr mode);
        // BOOL bFxStore is a 32-bit native integer. Undocumented, independently
        // read-probe before writing; never try a second signature on failure.
        [PreserveSig] int GetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, int fxStore, IntPtr key, IntPtr value);
        [PreserveSig] int SetPropertyValue([MarshalAs(UnmanagedType.LPWStr)] string id, int fxStore, IntPtr key, IntPtr value);
    }

    public sealed class SpeakerPolicyResult
    {
        public string ReadHResult { get; set; }
        public ushort ValueType { get; set; }
        public uint? Before { get; set; }
        public string WriteHResult { get; set; }
    }

    public static class CaptureFormatPolicy
    {
        // Only the two exact configurations observed on Pack46.
        public static byte[] BuildFormat(int channels, bool mix, uint mask)
        {
            if ((channels != 2 && channels != 6) ||
                (channels == 6 && mask != 0) ||
                (channels == 2 && mask != 0 && mask != 3))
                throw new ArgumentException("Unsupported capture format.");
            return BuildPcmFormat(channels, mix, mask);
        }

        public static byte[] BuildRenderFormat(int channels, bool mix)
        {
            if (channels != 2 && channels != 6)
                throw new ArgumentException("Unsupported render format.");
            return BuildPcmFormat(channels, mix, channels == 6 ? 63u : 3u);
        }

        private static byte[] BuildPcmFormat(int channels, bool mix, uint mask)
        {
            int bits = mix ? 32 : 24;
            int align = channels * (bits / 8);
            byte[] data = new byte[40];
            Put(data, 0, BitConverter.GetBytes((ushort)65534));
            Put(data, 2, BitConverter.GetBytes((ushort)channels));
            Put(data, 4, BitConverter.GetBytes(48000));
            Put(data, 8, BitConverter.GetBytes(48000 * align));
            Put(data, 12, BitConverter.GetBytes((ushort)align));
            Put(data, 14, BitConverter.GetBytes((ushort)bits));
            Put(data, 16, BitConverter.GetBytes((ushort)22));
            Put(data, 18, BitConverter.GetBytes((ushort)bits));
            Put(data, 20, BitConverter.GetBytes(mask));
            Put(data, 24, new Guid(mix ? "00000003-0000-0010-8000-00AA00389B71" :
                "00000001-0000-0010-8000-00AA00389B71").ToByteArray());
            return data;
        }

        private static void Put(byte[] dst, int offset, byte[] src)
        { Buffer.BlockCopy(src, 0, dst, offset, src.Length); }

        // Called only by the PowerShell guard after fresh PnP/endpoint validation.
        // No arbitrary formats, no default-device, property or visibility writes.
        // This method is not itself a security boundary.
        public static string Set(string captureId, int channels, uint deviceMask, uint mixMask)
        {
            if (IntPtr.Size != 8 || String.IsNullOrEmpty(captureId) ||
                !captureId.StartsWith("{0.0.1.00000000}.", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected a capture endpoint on x64.");
            byte[] device = BuildFormat(channels, false, deviceMask);
            byte[] mix = BuildFormat(channels, true, mixMask);
            return SetFormat(captureId, device, mix);
        }

        // Experimental render format only; does not directly set speaker properties.
        public static string SetRender(string renderId)
        {
            if (IntPtr.Size != 8 || String.IsNullOrEmpty(renderId) ||
                !renderId.StartsWith("{0.0.0.00000000}.", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected a render endpoint on x64.");
            return SetFormat(renderId, BuildRenderFormat(6, false), BuildRenderFormat(6, true));
        }

        [DllImport("ole32.dll")]
        private static extern int PropVariantClear(IntPtr value);

        public static byte[] BuildSpeakerKey()
        {
            byte[] key = new byte[20];
            Put(key, 0, new Guid("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E").ToByteArray());
            Put(key, 16, BitConverter.GetBytes(3u));
            return key;
        }

        public static byte[] BuildSpeakerValue()
        {
            byte[] value = new byte[24];
            Put(value, 0, BitConverter.GetBytes((ushort)19)); // VT_UI4
            Put(value, 8, BitConverter.GetBytes(63u));
            return value;
        }

        // Only transition a known stereo mask to 5.1. No registry access.
        // PS must independently validate the exact endpoint and format first.
        public static SpeakerPolicyResult SetRenderSpeakers(string renderId)
        {
            return SetRenderSpeakers(renderId, false);
        }

        // A fresh installation can have no speaker property. Accept only a
        // successful VT_EMPTY read matching an independently observed absence.
        public static SpeakerPolicyResult SetRenderSpeakers(string renderId, bool expectedMissing)
        {
            if (IntPtr.Size != 8 || String.IsNullOrEmpty(renderId) ||
                !renderId.StartsWith("{0.0.0.00000000}.", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected a render endpoint on x64.");
            var result = new SpeakerPolicyResult();
            object obj = null;
            IntPtr key = IntPtr.Zero, value = IntPtr.Zero;
            bool clear = false;
            try
            {
                key = Marshal.AllocCoTaskMem(20);
                value = Marshal.AllocCoTaskMem(24);
                Marshal.Copy(BuildSpeakerKey(), 0, key, 20);
                Marshal.Copy(new byte[24], 0, value, 24);
                obj = Activator.CreateInstance(Type.GetTypeFromCLSID(
                    new Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9"), true));
                var policy = (IFormatPolicy)obj;
                clear = true;
                int hr = policy.GetPropertyValue(renderId, 0, key, value);
                result.ReadHResult = "0x" + unchecked((uint)hr).ToString("X8");
                result.ValueType = (ushort)Marshal.ReadInt16(value);
                if (hr != 0) return result;
                if (expectedMissing)
                {
                    if (result.ValueType != 0) return result;
                }
                else
                {
                    if (result.ValueType != 19) return result;
                    result.Before = unchecked((uint)Marshal.ReadInt32(value, 8));
                    if (result.Before != 3) return result;
                }
                PropVariantClear(value);
                clear = false;
                Marshal.Copy(BuildSpeakerValue(), 0, value, 24);
                clear = true;
                hr = policy.SetPropertyValue(renderId, 0, key, value);
                result.WriteHResult = "0x" + unchecked((uint)hr).ToString("X8");
                return result;
            }
            finally
            {
                if (value != IntPtr.Zero)
                {
                    if (clear) PropVariantClear(value);
                    Marshal.FreeCoTaskMem(value);
                }
                if (key != IntPtr.Zero) Marshal.FreeCoTaskMem(key);
                if (obj != null && Marshal.IsComObject(obj)) Marshal.ReleaseComObject(obj);
            }
        }

        private static string SetFormat(string endpointId, byte[] device, byte[] mix)
        {
            object obj = null;
            IntPtr devicePtr = IntPtr.Zero, mixPtr = IntPtr.Zero;
            try
            {
                devicePtr = Marshal.AllocCoTaskMem(device.Length);
                mixPtr = Marshal.AllocCoTaskMem(mix.Length);
                Marshal.Copy(device, 0, devicePtr, device.Length);
                Marshal.Copy(mix, 0, mixPtr, mix.Length);
                obj = Activator.CreateInstance(Type.GetTypeFromCLSID(
                    new Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9"), true));
                int hr = ((IFormatPolicy)obj).SetDeviceFormat(endpointId, devicePtr, mixPtr);
                return "0x" + unchecked((uint)hr).ToString("X8");
            }
            finally
            {
                if (mixPtr != IntPtr.Zero) Marshal.FreeCoTaskMem(mixPtr);
                if (devicePtr != IntPtr.Zero) Marshal.FreeCoTaskMem(devicePtr);
                if (obj != null && Marshal.IsComObject(obj)) Marshal.ReleaseComObject(obj);
            }
        }
    }
}
