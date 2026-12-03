# Pairing File Guide — Hedgehog

For **Hedgehog** to communicate with the local tunnel and enable JIT for apps on your iPhone/iPad (without staying connected to a computer), you need to generate a pairing file (`.mobiledevicepairing`).

## What You Will Need
* A computer (Windows, macOS, or Linux)
* A USB cable to connect your iPhone/iPad
* The **idevice_pair** (or **JitterbugPair**) tool

---

## Step 1: Download the pairing generator
Download the latest version of **idevice_pair** for your operating system (Windows, macOS, or Linux) from the project's official GitHub repository.

## Step 2: Connect and trust the device
1. Unlock your iPhone/iPad.
2. Connect it to your computer via USB cable.
3. If the **"Trust This Computer?"** prompt appears on your device, tap **Trust** and enter your passcode.

## Step 3: Generate the pairing file
1. Open Terminal (or Command Prompt / PowerShell on Windows) in the folder where you downloaded `idevice_pair`.
2. Run the command for your operating system:

   * **Windows:**
     ```cmd
     idevice_pair.exe pair
     ```
   * **macOS / Linux:**
     ```bash
     ./idevice_pair pair
     ```

3. If successful, a `.mobiledevicepairing` file will be created in the same folder (usually named with your device's UDID).

## Step 4: Transfer the file to your iPhone/iPad
Send this `.mobiledevicepairing` file to your iOS device using:
* **AirDrop** (if on a Mac)
* **iCloud Drive / Google Drive / Telegram** (send it to yourself and save it in the **Files** app)

## Step 5: Import into Hedgehog
1. Open the **Hedgehog** app on your iPhone/iPad.
2. Select the option to import the pairing file (or open the file directly from the **Files** app and share it to Hedgehog).
3. Once imported, the local tunnel can be started to enable JIT for the emulators in the list.

---

## Troubleshooting
* **Connection error / device not found:** Check that the USB cable is properly connected and, on Windows, make sure iTunes or Apple drivers are installed.
* **Pairing stopped working:** If you restore your device, update iOS, or switch computers, you may need to generate a new `.mobiledevicepairing` file by repeating the steps above.
