using System;
using System.Collections.Generic;
using Windows.Devices.Enumeration;
using Windows.Foundation;

namespace MossZero {
    public sealed class BluetoothWatch : IDisposable {
        private readonly DeviceWatcher watcher;
        private readonly TypedEventHandler<DeviceWatcher, DeviceInformation> added;
        private readonly TypedEventHandler<DeviceWatcher, DeviceInformationUpdate> updated, removed;
        private readonly Dictionary<string, BluetoothResult> results = new Dictionary<string, BluetoothResult>();
        private readonly object gate = new object();

        public BluetoothWatch(string query, string transport, string[] properties) {
            watcher = DeviceInformation.CreateWatcher(query, properties, DeviceInformationKind.AssociationEndpoint);
            added = (sender, device) => {
                lock (gate) {
                    var item = new BluetoothResult {
                        Name = device.Name, Transport = transport, Paired = device.Pairing.IsPaired, Id = device.Id
                    };
                    item.Update(device.Properties);
                    results[item.Id] = item;
                }
            };
            updated = (sender, change) => {
                lock (gate) {
                    BluetoothResult item;
                    if (results.TryGetValue(change.Id, out item)) item.Update(change.Properties);
                }
            };
            removed = (sender, change) => {
                lock (gate) { results.Remove(change.Id); }
            };
            watcher.Added += added;
            watcher.Updated += updated;
            watcher.Removed += removed;
        }

        public string Status { get { return watcher.Status.ToString(); } }
        public void Start() { watcher.Start(); }

        public BluetoothResult[] Snapshot() {
            lock (gate) {
                var snapshot = new List<BluetoothResult>();
                foreach (var item in results.Values) snapshot.Add(item.Copy());
                return snapshot.ToArray();
            }
        }

        public void Dispose() {
            if (watcher.Status == DeviceWatcherStatus.Started ||
                watcher.Status == DeviceWatcherStatus.EnumerationCompleted) watcher.Stop();
            watcher.Added -= added;
            watcher.Updated -= updated;
            watcher.Removed -= removed;
        }
    }

    public sealed class BluetoothResult {
        public string Name { get; set; }
        public string Transport { get; set; }
        public string Id { get; set; }
        public bool Paired { get; set; }
        public string Address { get; private set; }
        public bool? Connected { get; private set; }
        public bool? Present { get; private set; }
        public int? Signal { get; private set; }

        internal void Update(IReadOnlyDictionary<string, object> properties) {
            object value;
            if (properties.TryGetValue("System.ItemNameDisplay", out value) && value is string) Name = (string)value;
            if (properties.TryGetValue("System.Devices.Aep.DeviceAddress", out value)) Address = value as string;
            if (properties.TryGetValue("System.Devices.Aep.IsPaired", out value) && value is bool) Paired = (bool)value;
            if (properties.TryGetValue("System.Devices.Aep.IsConnected", out value)) Connected = value as bool?;
            if (properties.TryGetValue("System.Devices.Aep.IsPresent", out value)) Present = value as bool?;
            if (properties.TryGetValue("System.Devices.Aep.SignalStrength", out value)) Signal = value as int?;
        }

        internal BluetoothResult Copy() { return (BluetoothResult)MemberwiseClone(); }
    }
}
