# Pairing Guide — Hedgehog

Hedgehog uses the same iDevice Remote Pairing file format as StikDebug. Keep the pairing file private: it contains credentials for your device.

## On-device pairing (iOS/iPadOS 27+)

1. Open Hedgehog on the iPhone or iPad that will use JIT.
2. Select **Pair on this device**.
3. Allow local network access when iOS asks.
4. Complete the pairing prompt shown by iOS. Hedgehog displays the pairing PIN in the pairing panel when the Remote Pairing service requests it; follow the instructions shown by the system.
5. Hedgehog saves the pairing data as `Application Support/Pairing/pairingFile.plist`.

Hedgehog advertises the same `_remotepairing-pairable-host._tcp` Bonjour service and uses the same `pairable_host_prepare` / `pairable_host_accept_fd` iDevice FFI operations as StikDebug. The advertised host name uses the `StikDebug-` prefix so the system pairing flow recognizes the same protocol.

## Import an existing pairing file

On iOS/iPadOS 26, or whenever on-device pairing is unavailable:

1. Generate the pairing file with a supported tool such as `idevice_pair`, JitterbugPair, or iloader on a computer.
2. Transfer the `.mobiledevicepairing` or `.mobiledevicepair` file to the Files app.
3. Open Hedgehog and choose **Import file**, or open the pairing file from Files and share it with Hedgehog.
4. Hedgehog validates the file through iDevice FFI and stores it with private file permissions.

## Re-pairing

Resetting or changing the device passcode, restoring the device, or invalidating its trust record can invalidate the pairing file. Import or create a new pairing file in that case.

Do not attach pairing files to bug reports, commit them to Git repositories, or share them with other people.
