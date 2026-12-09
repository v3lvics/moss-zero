using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace MossZero
{
    // Native Wi-Fi keeps Windows-managed profiles and credentials outside Moss Zero.
    public sealed class EpsonWifi : IDisposable
    {
        private IntPtr handle;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct Interface
        {
            public Guid Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string Description;
            public int State;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct AvailableNetwork
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string Profile;
            public uint SsidLength;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)]
            public byte[] Ssid;
            public uint BssType;
            public uint BssidCount;
            public int Connectable;
            public uint Reason;
            public uint PhyCount;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 8)]
            public uint[] PhyTypes;
            public int MorePhyTypes;
            public uint Signal;
            public int Security;
            public uint AuthAlgorithm;
            public uint CipherAlgorithm;
            public uint Flags;
            public uint Reserved;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct Connection
        {
            public uint Mode;
            [MarshalAs(UnmanagedType.LPWStr)]
            public string Profile;
            public IntPtr Ssid;
            public IntPtr BssidList;
            public uint BssType;
            public uint Flags;
        }

        public sealed class Network
        {
            public string Profile;
            public string Ssid;
            public uint Signal;
            public bool Connectable;
        }

        [DllImport("wlanapi.dll")]
        private static extern uint WlanOpenHandle(uint version, IntPtr reserved, out uint negotiated, out IntPtr client);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanCloseHandle(IntPtr client, IntPtr reserved);
        [DllImport("wlanapi.dll")]
        private static extern void WlanFreeMemory(IntPtr memory);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanEnumInterfaces(IntPtr client, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanGetAvailableNetworkList(IntPtr client, ref Guid id, uint flags, IntPtr reserved, out IntPtr list);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanQueryInterface(IntPtr client, ref Guid id, uint opcode, IntPtr reserved,
            out uint size, out IntPtr data, out uint valueType);
        [DllImport("wlanapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint WlanConnect(IntPtr client, ref Guid id, ref Connection parameters, IntPtr reserved);
        [DllImport("wlanapi.dll")]
        private static extern uint WlanDisconnect(IntPtr client, ref Guid id, IntPtr reserved);

        public EpsonWifi()
        {
            uint negotiated;
            Check(WlanOpenHandle(2, IntPtr.Zero, out negotiated, out handle));
        }

        public void Dispose()
        {
            if (handle == IntPtr.Zero) return;
            WlanCloseHandle(handle, IntPtr.Zero);
            handle = IntPtr.Zero;
        }

        private static void Check(uint code)
        {
            if (code == 0) return;
            if (code == 5)
                throw new InvalidOperationException("Windows denied Wi-Fi access. Check WLAN permissions and Windows location access.");
            throw new Win32Exception((int)code);
        }

        public Interface[] Interfaces()
        {
            IntPtr list;
            Check(WlanEnumInterfaces(handle, IntPtr.Zero, out list));
            try
            {
                int count = Marshal.ReadInt32(list);
                int size = Marshal.SizeOf(typeof(Interface));
                var result = new Interface[count];
                for (int i = 0; i < count; i++)
                    result[i] = (Interface)Marshal.PtrToStructure(IntPtr.Add(list, 8 + i * size), typeof(Interface));
                return result;
            }
            finally { WlanFreeMemory(list); }
        }

        public Network[] Networks(Guid id)
        {
            IntPtr list;
            Check(WlanGetAvailableNetworkList(handle, ref id, 0, IntPtr.Zero, out list));
            try
            {
                int count = Marshal.ReadInt32(list);
                int size = Marshal.SizeOf(typeof(AvailableNetwork));
                var result = new List<Network>();
                for (int i = 0; i < count; i++)
                {
                    var item = (AvailableNetwork)Marshal.PtrToStructure(IntPtr.Add(list, 8 + i * size), typeof(AvailableNetwork));
                    var ssid = Encoding.UTF8.GetString(item.Ssid, 0, (int)Math.Min(32u, item.SsidLength));
                    result.Add(new Network { Profile = item.Profile, Ssid = ssid, Signal = item.Signal, Connectable = item.Connectable != 0 });
                }
                return result.ToArray();
            }
            finally { WlanFreeMemory(list); }
        }

        public string CurrentProfile(Guid id)
        {
            IntPtr data;
            uint size, valueType;
            // wlan_intf_opcode_current_connection gives the state, mode, and profile name.
            uint code = WlanQueryInterface(handle, ref id, 7, IntPtr.Zero, out size, out data, out valueType);
            if (code == 5023) return null; // Association is not connected.
            Check(code);
            try
            {
                if (size < 520 || Marshal.ReadInt32(data) != 1) return null;
                string profile = Marshal.PtrToStringUni(IntPtr.Add(data, 8), 256);
                int terminator = profile.IndexOf('\0');
                return terminator < 0 ? profile : profile.Substring(0, terminator);
            }
            finally { WlanFreeMemory(data); }
        }

        public void Connect(Guid id, string profile)
        {
            var parameters = new Connection { Mode = 0, Profile = profile, BssType = 3 };
            Check(WlanConnect(handle, ref id, ref parameters, IntPtr.Zero));
        }

        public void Disconnect(Guid id)
        {
            uint code = WlanDisconnect(handle, ref id, IntPtr.Zero);
            if (code != 5023) Check(code);
        }
    }
}
