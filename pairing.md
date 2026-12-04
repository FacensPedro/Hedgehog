# Pairing Guide — Hedgehog

Hedgehog uses the iDevice Remote Pairing file format and the same pairable-host Bonjour service contract as StikDebug. Pairing files contain credentials and must remain private.

## Pair this iPhone or iPad (iOS/iPadOS 27+)

1. Open Hedgehog and select **Pair this device**.
2. Allow Local Network access when iOS asks. The app checks the permission before advertising the service.
3. Open **Settings → Privacy & Security → Developer Mode**.
4. Select the Hedgehog/StikDebug pairing host shown on the pairing screen.
5. Enter the six-digit code shown in Hedgehog or in its notification.
6. Hedgehog validates and stores the pairing file. The current local pairing file is preserved unless a new local pairing succeeds.

The pairing flow advertises `_remotepairing-pairable-host._tcp`, uses `pairable_host_prepare` and `pairable_host_accept_fd`, detects whether the connecting device is local or remote, and verifies remote pairings over `_remotepairing._tcp`.

## Pair a different iPhone or iPad

1. Start **Pair this device** on Hedgehog.
2. On the other device, open **Settings → Privacy & Security → Developer Mode** and choose the advertised Hedgehog/StikDebug host.
3. Enter the PIN shown by Hedgehog.
4. After remote pairing verification, Hedgehog creates a separate export file.
5. Use **Share pairing file** to transfer it to the other device or to a trusted computer.

Remote pairing does not replace Hedgehog's local pairing file. Import the exported file on the other device if it will be used there.

## Import an existing pairing file

1. Generate a pairing file using a supported pairing tool.
2. Transfer the `.mobiledevicepairing`, `.mobiledevicepair`, or plist file to the Files app.
3. Open Hedgehog and choose **Import pairing file**, or open the file from Files and select Hedgehog.
4. Hedgehog validates the file through the iDevice FFI before saving it.

The active pairing file is stored in Application Support and mirrored to Documents for Finder/Files access. Legacy `rp_pairing_file.plist` locations are migrated when the app starts.

## RSD connection settings

The default tunnel endpoint is `10.7.0.1`. Open **Connection Settings** to override the IPv4 address or enter a Remote Pairing port. Leave the port empty to discover it through Bonjour. A manual port should only be used when automatic discovery cannot resolve the endpoint.

## Security and cleanup

- Pairing files are private credentials. Do not commit them, attach them to logs, or send them to untrusted people.
- Hedgehog stores its active pairing file with owner-only permissions and iOS file protection.
- If a device is restored, its trust record changes, or the pairing file stops working, import or create a new pairing file.
- Cancelling pairing closes the listener and accepted socket and preserves the existing active pairing file.
