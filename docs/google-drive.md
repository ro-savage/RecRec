# Share a video on Google Drive

**Upload** in the editor publishes a new 1080p Balanced MP4 of the entire edit to one saved Google Drive folder. The camera, sound mix, trims and zooms follow the edit. Visible captions are burned into the picture. Check the captions button in the player before uploading. RecRec keeps the project, individual tracks, separate transcript and logs on this Mac.

## Connect your account

1. Choose **Project → Google Drive…**. If you see **Import client JSON…**, follow the [source build setup](#configure-a-source-build) below first.
2. Select **Connect Google Drive…**, sign in to Google in your browser and choose a writable folder. A dedicated private folder is a good starting point.
3. Check the email and folder in RecRec. **Use this folder** saves the connection in macOS Keychain. If you started from **Upload**, the button says **Save and upload** and also publishes this video.

RecRec uses [Google Picker](https://developers.google.com/workspace/drive/picker/guides/desktop-mobile-picker) and requests the `drive.file` permission to work with selected items and files it creates. You do not need Google Drive for desktop.

## Share and manage

After setup, **Upload starts immediately**. Each click creates a separate video. RecRec asks Drive for **Anyone with the link · Viewer**, with public search discovery off, on the new video only. It checks access before offering **Copy link** and **Open in Drive**. Anyone you send the link to can pass it along. Drive may take time to process playback.

- The folder's permissions remain unchanged. [Existing folder access is inherited](https://developers.google.com/workspace/drive/api/guides/manage-sharing), so existing collaborators may have extra rights. RecRec checks for broader public access before uploading. Workspace policies can block link sharing. If that happens, open the folder to inspect the video. **Retry sharing** in the same sheet works on the existing file.
- You can cancel rendering or transfer. Interrupted transfers retry within the current session. If the last chunk may have arrived, check the folder before starting another upload. Temporary renders are removed when the operation ends.
- Use **Project → Google Drive… → Change account or folder…** to reconnect. [Google's token expiration rules](https://developers.google.com/identity/protocols/oauth2#expiration) can require signing in again after seven days for an external project in Testing.
- **Disconnect** removes the saved client, account, folder and refresh token from this Mac's Keychain. You can also revoke app access from your [Google account](https://myaccount.google.com/connections). To stop sharing a previous upload, change that video's general access in Drive. Disconnecting leaves previous uploads and links in place.

## Configure a source build

The public source contains no Google credentials. Skip this section if you have a configured build with a **Connect Google Drive…** button.

1. Choose or [create a Google Cloud project](https://console.cloud.google.com/projectcreate). Enable the [Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) and [Google Picker API](https://console.cloud.google.com/apis/library/picker.googleapis.com) in that same project.
2. Set up [Google Auth Platform](https://console.cloud.google.com/auth/branding) with an app name and contact details. For a personal Google account, choose **External** and add yourself as a [test user](https://console.cloud.google.com/auth/audience) while in Testing. Under [Data Access](https://console.cloud.google.com/auth/scopes) add only `https://www.googleapis.com/auth/drive.file`. [Google's scope guide](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) explains access to items selected in the picker and files the app creates.
3. Under [Clients](https://console.cloud.google.com/auth/clients), create an OAuth client of type **Desktop app**. Download the client JSON when Google offers it. Keep it private and outside the project folder and Git.
4. For a local build, choose **Import client JSON…** in RecRec. Select the downloaded file and follow [Connect your account](#connect-your-account).

## Build for a team or friends

Configure one Google project for your distribution. Choose **External** for people outside your Workspace organization and invite their Google accounts as test users during testing. Personal mode works only for the project creator. See [Google’s audience options](https://support.google.com/cloud/answer/15544987) and [publishing requirements](https://developers.google.com/identity/protocols/oauth2/policies) before distributing more broadly.

Set the following variable for the packaging command only. Supply the absolute path to a Desktop app JSON **outside the checkout**.

```sh
RECREC_GOOGLE_CLIENT_FILE="$HOME/.config/recrec/desktop.json" ./scripts/build.sh
```

The packager includes only the desktop client ID and its associated client secret in the signed app. Every recipient can extract those values. [Installed apps are public OAuth clients](https://developers.google.com/identity/protocols/oauth2/native-app). Use a dedicated desktop client with PKCE. Never supply a server credential, service account, API key, access token or user refresh token. Keep the configured app and its archives out of Git. A normal build without this variable contains no client configuration.

Each person authorizes their own Google account. The connection and refresh token stay in their Mac’s Keychain. The browser returns to a temporary listener on the same Mac. RecRec sends the video directly to Google Drive. No RecRec backend handles your recording or signs in on your behalf.
