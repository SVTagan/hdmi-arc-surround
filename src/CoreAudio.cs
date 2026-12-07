// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
// MMDevice/WASAPI diagnostics. Enumeration is read-only. Explicit access probe initializes but never starts capture.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace HdmiArcSurround
{
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int flow, uint mask, out IMMDeviceCollection devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice device);
        [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceCollection
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int Item(uint index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, uint clsCtx, IntPtr parameters,
            [MarshalAs(UnmanagedType.IUnknown)] out object instance);
        [PreserveSig] int OpenPropertyStore(uint access, out IPropertyStore properties);
        [PreserveSig] int GetId(out IntPtr id);
        [PreserveSig] int GetState(out uint state);
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioClient
    {
        // Initialize is used only by the explicit capture-access probe.
        [PreserveSig] int Initialize(int mode, uint flags, long duration, long periodicity,
            IntPtr format, IntPtr session);
        [PreserveSig] int GetBufferSize(out uint frames);
        [PreserveSig] int GetStreamLatency(out long latency);
        [PreserveSig] int GetCurrentPadding(out uint frames);
        [PreserveSig] int IsFormatSupported(int mode, IntPtr format, IntPtr closest);
        [PreserveSig] int GetMixFormat(out IntPtr format);
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct PropertyKey
    {
        public Guid FormatId;
        public uint PropertyId;
        public PropertyKey(string id, uint pid) { FormatId = new Guid(id); PropertyId = pid; }
    }

    // Native x64 PROPVARIANT: union starts at 8, BLOB pointer at 16.
    // The application entry point explicitly requires x64 Windows PowerShell.
    [StructLayout(LayoutKind.Explicit, Size = 24)]
    internal struct PropVariant
    {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(8)] public uint UInt32;
        [FieldOffset(16)] public IntPtr BlobPointer;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"),
     InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int GetAt(uint index, out PropertyKey key);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
    }

    public sealed class DeviceWaveFormat
    {
        public int Tag { get; set; }
        public int Channels { get; set; }
        public uint Rate { get; set; }
        public int ContainerBits { get; set; }
        public int? ValidBits { get; set; }
        public uint? ChannelMask { get; set; }
        public string SubFormat { get; set; }
        public string RawBase64 { get; set; }
    }

    public sealed class CaptureAccessResult
    {
        public string State { get; set; }
        public string Stage { get; set; }
        public string HResult { get; set; }
    }

    public sealed class ProbeResult
    {
        public string State { get; set; }
        public string ExtendedHResult { get; set; }
        public string PlainHResult { get; set; }
    }

    public sealed class AudioEndpoint
    {
        public string Id { get; set; }
        public string Flow { get; set; }
        public uint State { get; set; }
        public int? MixChannels { get; set; }
        public int? MixRate { get; set; }
        public int? MixBits { get; set; }
        public string MixHResult { get; set; }
        public DeviceWaveFormat MixFormat { get; set; }
        public string ActivationHResult { get; set; }
        public DeviceWaveFormat DeviceFormat { get; set; }
        public string DeviceFormatStatus { get; set; }
        public uint? PhysicalSpeakers { get; set; }
        public string PhysicalSpeakersStatus { get; set; }
        public string PropertyStoreHResult { get; set; }
        public ProbeResult Ac3At48k { get; set; }
        public ProbeResult Ac3At44k { get; set; }
    }

    public static class CoreAudio
    {
        private static readonly Guid EnumeratorClass = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");
        private static readonly Guid DolbyDigital = new Guid("00000092-0000-0010-8000-00AA00389B71");
        private const int Unsupported = unchecked((int)0x88890008);

        [DllImport("ole32.dll")]
        private static extern int PropVariantClear(ref PropVariant value);

        public static DeviceWaveFormat ParseDeviceFormat(byte[] data)
        {
            if (data == null || data.Length < 16 || data.Length > 4096 || data.Length == 17)
                throw new ArgumentException("Invalid WAVEFORMAT length.");
            int tag = BitConverter.ToUInt16(data, 0);
            int extra = data.Length >= 18 ? BitConverter.ToUInt16(data, 16) : 0;
            if (data.Length == 16 && tag != 1)
                throw new ArgumentException("Truncated WAVEFORMATEX.");
            if (data.Length >= 18 && extra > data.Length - 18)
                throw new ArgumentException("Truncated WAVEFORMATEX extension.");
            var format = new DeviceWaveFormat {
                Tag = tag, Channels = BitConverter.ToUInt16(data, 2),
                Rate = BitConverter.ToUInt32(data, 4), ContainerBits = BitConverter.ToUInt16(data, 14),
                RawBase64 = Convert.ToBase64String(data)
            };
            if (format.Channels == 0 || format.Rate == 0)
                throw new ArgumentException("Invalid channel count or sample rate.");
            if (tag == 0xfffe)
            {
                if (extra < 22 || data.Length < 40)
                    throw new ArgumentException("Truncated WAVEFORMATEXTENSIBLE.");
                format.ValidBits = BitConverter.ToUInt16(data, 18);
                format.ChannelMask = BitConverter.ToUInt32(data, 20);
                var guid = new byte[16];
                Buffer.BlockCopy(data, 24, guid, 0, 16);
                format.SubFormat = new Guid(guid).ToString();
            }
            else if (tag == 1 || tag == 3)
                format.ValidBits = format.ContainerBits;
            return format;
        }

        private static void ReadDeviceFormat(IPropertyStore store, AudioEndpoint result)
        {
            var key = new PropertyKey("F19F064D-082C-4E27-BC73-6882A1BB8E4C", 0);
            PropVariant value = new PropVariant();
            try
            {
                int hr = store.GetValue(ref key, out value);
                if (hr != 0) { result.DeviceFormatStatus = Hex(hr); return; }
                if (value.Type == 0) { result.DeviceFormatStatus = "Missing"; return; }
                if (value.Type != 65 || value.BlobPointer == IntPtr.Zero ||
                    value.UInt32 < 16 || value.UInt32 > 4096)
                { result.DeviceFormatStatus = "InvalidBlob"; return; }
                byte[] data = new byte[(int)value.UInt32];
                Marshal.Copy(value.BlobPointer, data, 0, data.Length);
                try { result.DeviceFormat = ParseDeviceFormat(data); result.DeviceFormatStatus = "Read"; }
                catch (ArgumentException) { result.DeviceFormatStatus = "InvalidFormat"; }
            }
            finally { PropVariantClear(ref value); }
        }

        private static void ReadPhysicalSpeakers(IPropertyStore store, AudioEndpoint result)
        {
            var key = new PropertyKey("1DA5D803-D492-4EDD-8C23-E0C0FFEE7F0E", 3);
            PropVariant value = new PropVariant();
            try
            {
                int hr = store.GetValue(ref key, out value);
                if (hr != 0) { result.PhysicalSpeakersStatus = Hex(hr); return; }
                if (value.Type == 0) { result.PhysicalSpeakersStatus = "Missing"; return; }
                if (value.Type != 19) { result.PhysicalSpeakersStatus = "InvalidType"; return; }
                result.PhysicalSpeakers = value.UInt32;
                result.PhysicalSpeakersStatus = "Read";
            }
            finally { PropVariantClear(ref value); }
        }

        private static void ReadEndpointProperties(IMMDevice device, AudioEndpoint result)
        {
            if (IntPtr.Size != 8) throw new PlatformNotSupportedException("x64 required.");
            IPropertyStore store = null;
            result.DeviceFormatStatus = "Unknown";
            result.PhysicalSpeakersStatus = "Unknown";
            try
            {
                int hr = device.OpenPropertyStore(0, out store); // STGM_READ
                result.PropertyStoreHResult = Hex(hr);
                if (hr != 0 || store == null) return;
                ReadDeviceFormat(store, result);
                ReadPhysicalSpeakers(store, result);
            }
            finally { Release(store); }
        }

        private static string Hex(int hr) { return "0x" + unchecked((uint)hr).ToString("X8"); }
        private static void Check(int hr) { if (hr < 0) Marshal.ThrowExceptionForHR(hr); }
        private static void Release(object obj)
        {
            if (obj != null && Marshal.IsComObject(obj)) Marshal.ReleaseComObject(obj);
        }

        // Match pinned engine 0.1.5: 2-channel 16-bit carrier, 5.1 mask,
        // extended 52-byte format first, then plain 40-byte format.
        // Explicit little-endian fields avoid CLR structure padding.
        public static byte[] BuildAc3Format(int rate, bool extended)
        {
            if (rate != 48000 && rate != 44100) throw new ArgumentOutOfRangeException("rate");
            byte[] data = new byte[extended ? 52 : 40];
            Put16(data, 0, 0xfffe); Put16(data, 2, 2);
            Put32(data, 4, rate); Put32(data, 8, rate * 4);
            Put16(data, 12, 4); Put16(data, 14, 16);
            Put16(data, 16, extended ? 34 : 22);
            Put16(data, 18, 16); Put32(data, 20, 0x3f);
            Buffer.BlockCopy(DolbyDigital.ToByteArray(), 0, data, 24, 16);
            if (extended) { Put32(data, 40, rate); Put32(data, 44, 6); }
            return data;
        }

        private static void Put16(byte[] b, int offset, int v)
        {
            b[offset] = (byte)v; b[offset + 1] = (byte)(v >> 8);
        }
        private static void Put32(byte[] b, int offset, int v)
        {
            for (int i = 0; i < 4; i++) b[offset + i] = (byte)(v >> (8 * i));
        }

        public static string ClassifyProbe(int extended, int? plain)
        {
            if (extended == 0 || plain == 0) return "Supported";
            if (extended == Unsupported && plain == Unsupported) return "Unsupported";
            return "Unknown";
        }

        private static int Query(IAudioClient client, int rate, bool extended)
        {
            byte[] data = BuildAc3Format(rate, extended);
            IntPtr ptr = Marshal.AllocCoTaskMem(data.Length);
            try
            {
                Marshal.Copy(data, 0, ptr, data.Length);
                return client.IsFormatSupported(1, ptr, IntPtr.Zero);
            }
            finally { Marshal.FreeCoTaskMem(ptr); }
        }

        private static ProbeResult Probe(IAudioClient client, int rate)
        {
            int extended = Query(client, rate, true);
            int? plain = extended == 0 ? (int?)null : Query(client, rate, false);
            return new ProbeResult { State = ClassifyProbe(extended, plain),
                ExtendedHResult = Hex(extended), PlainHResult = plain.HasValue ? Hex(plain.Value) : null };
        }

        private static AudioEndpoint Describe(IMMDevice device, int flow)
        {
            IntPtr id = IntPtr.Zero;
            var result = new AudioEndpoint { Flow = flow == 0 ? "Render" : "Capture" };
            try
            {
                Check(device.GetId(out id));
                result.Id = Marshal.PtrToStringUni(id);
                if (String.IsNullOrEmpty(result.Id)) throw new InvalidOperationException("Empty endpoint ID.");
            }
            finally { if (id != IntPtr.Zero) Marshal.FreeCoTaskMem(id); }
            uint state;
            Check(device.GetState(out state));
            result.State = state;
            ReadEndpointProperties(device, result);
            object instance = null;
            try
            {
                Guid iid = typeof(IAudioClient).GUID;
                int hr = device.Activate(ref iid, 23, IntPtr.Zero, out instance);
                result.ActivationHResult = Hex(hr);
                if (hr != 0 || instance == null)
                {
                    if (flow == 0)
                    {
                        result.Ac3At48k = new ProbeResult { State = "Unknown" };
                        result.Ac3At44k = new ProbeResult { State = "Unknown" };
                    }
                    return result;
                }
                var client = (IAudioClient)instance;
                IntPtr format = IntPtr.Zero;
                try
                {
                    hr = client.GetMixFormat(out format);
                    result.MixHResult = Hex(hr);
                    if (hr == 0 && format != IntPtr.Zero)
                    {
                        result.MixChannels = (ushort)Marshal.ReadInt16(format, 2);
                        result.MixRate = Marshal.ReadInt32(format, 4);
                        result.MixBits = (ushort)Marshal.ReadInt16(format, 14);
                        int extra = (ushort)Marshal.ReadInt16(format, 16);
                        if (extra <= 4078)
                        {
                            byte[] bytes = new byte[18 + extra];
                            Marshal.Copy(format, bytes, 0, bytes.Length);
                            try { result.MixFormat = ParseDeviceFormat(bytes); }
                            catch (ArgumentException) { }
                        }
                    }
                }
                finally { if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format); }
                if (flow == 0)
                {
                    result.Ac3At48k = Probe(client, 48000);
                    result.Ac3At44k = Probe(client, 44100);
                }
                return result;
            }
            finally { Release(instance); }
        }

        public static string ClassifyCaptureAccess(int hr)
        {
            if (hr == 0) return "Allowed";
            if (hr == unchecked((int)0x80070005)) return "AccessDenied";
            return "Unknown";
        }

        private static CaptureAccessResult AccessResult(string stage, int hr)
        {
            return new CaptureAccessResult {
                Stage = stage, HResult = Hex(hr),
                State = hr == 0 && stage != "Initialize" ? "Unknown" : ClassifyCaptureAccess(hr)
            };
        }

        // Caller must confirm VB-CABLE membership and explicit user consent.
        // Never calls Start/GetService/GetBuffer; no audio samples are obtained.
        public static CaptureAccessResult TestCaptureAccess(string captureId)
        {
            if (IntPtr.Size != 8 || String.IsNullOrEmpty(captureId) ||
                !captureId.StartsWith("{0.0.1.00000000}.", StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected a capture endpoint on x64.");
            IMMDeviceEnumerator enumerator = null;
            IMMDevice device = null;
            object instance = null;
            IntPtr format = IntPtr.Zero;
            try
            {
                enumerator = (IMMDeviceEnumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(EnumeratorClass, true));
                int hr = enumerator.GetDevice(captureId, out device);
                if (hr != 0 || device == null) return AccessResult("GetDevice", hr);
                uint state;
                hr = device.GetState(out state);
                if (hr != 0) return AccessResult("GetState", hr);
                if (state != 1) return new CaptureAccessResult { Stage = "GetState", State = "Unknown", HResult = Hex(hr) };
                Guid iid = typeof(IAudioClient).GUID;
                hr = device.Activate(ref iid, 23, IntPtr.Zero, out instance);
                if (hr != 0 || instance == null) return AccessResult("Activate", hr);
                var client = (IAudioClient)instance;
                hr = client.GetMixFormat(out format);
                if (hr != 0 || format == IntPtr.Zero) return AccessResult("GetMixFormat", hr);
                // Recheck the exact expected shared capture format in this client.
                if ((ushort)Marshal.ReadInt16(format, 0) != 65534 ||
                    (ushort)Marshal.ReadInt16(format, 16) != 22)
                    return new CaptureAccessResult { Stage = "MixFormat", State = "Unknown" };
                byte[] bytes = new byte[40];
                Marshal.Copy(format, bytes, 0, bytes.Length);
                if (Convert.ToBase64String(bytes) != "/v8GAIC7AAAAlBEAGAAgABYAIAAAAAAAAwAAAAAAEACAAACqADibcQ==")
                    return new CaptureAccessResult { Stage = "MixFormat", State = "Unknown" };
                hr = client.Initialize(0, 0, 0, 0, format, IntPtr.Zero);
                return AccessResult("Initialize", hr);
            }
            finally
            {
                if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format);
                Release(instance);
                Release(device);
                Release(enumerator);
            }
        }

        public static AudioEndpoint[] Enumerate()
        {
            var result = new List<AudioEndpoint>();
            var enumerator = (IMMDeviceEnumerator)Activator.CreateInstance(Type.GetTypeFromCLSID(EnumeratorClass, true));
            try
            {
                for (int flow = 0; flow < 2; flow++)
                {
                    IMMDeviceCollection devices = null;
                    try
                    {
                        Check(enumerator.EnumAudioEndpoints(flow, 1, out devices)); // DEVICE_STATE_ACTIVE
                        uint count;
                        Check(devices.GetCount(out count));
                        for (uint i = 0; i < count; i++)
                        {
                            IMMDevice device = null;
                            try
                            {
                                Check(devices.Item(i, out device));
                                result.Add(Describe(device, flow));
                            }
                            finally { Release(device); }
                        }
                    }
                    finally { Release(devices); }
                }
            }
            finally { Release(enumerator); }
            return result.ToArray();
        }
    }
}
