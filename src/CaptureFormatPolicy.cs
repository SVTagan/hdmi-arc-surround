// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
// Experimental, undocumented IPolicyConfig ABI. Only first four slots used.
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
