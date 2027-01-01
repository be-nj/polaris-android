[![Actions Status](https://github.com/be-nj/polaris-android/workflows/Build/badge.svg)](https://github.com/be-nj/polaris-android/actions)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE-MIT)


# Polaris Android

Android client for [Polaris](https://github.com/agersant/polaris).

## About this fork

This is a fork of [agersant/polaris-android](https://github.com/agersant/polaris-android), made to go along with the [be-nj/polaris](https://github.com/be-nj/polaris) fork of the server. It adds:

| Feature | Description |
| --- | --- |
| 🔑 **Single sign-on** | When the server offers [single sign-on](https://github.com/be-nj/polaris/blob/master/docs/SSO.md) providers (Authelia, authentik, Keycloak, …), the login screen has a button for each of them. Signing in happens in the browser of the device, where password managers and passkeys are available. |
| 🚗 **Android Auto library** | Browse the collection from the car display like in a streaming app: recently added albums, artists from A to Z with their pictures, playlists, genres and folders. Albums are shown with their covers. Songs can also be requested by voice. |
| 🧑‍🎤 **Pictures of artists** | Artists are shown with their picture, when the server provides one. |
| 👆 **Tap to play** | Tapping a song plays it right away, followed by the rest of its album or folder. A long press opens its menu. |
| 📈 **Scrobbling** | Songs you listen to are added to your listening history, when you have [set it up](https://github.com/be-nj/polaris/blob/master/docs/SCROBBLING.md) in the web client. This includes songs played offline, which are reported once the server can be reached. |
| 📥 **Missing albums** | The search also shows albums which are not in the collection. They can be added to it with one tap, when the server is [set up for this](https://github.com/be-nj/polaris/blob/master/docs/ALBUM_REQUESTS.md). |
| 🔒 **Security** | Server addresses are tried over HTTPS first, with a warning on the login screen for servers without HTTPS. The session is kept in the secure storage of the device, left out of backups, never put in addresses (or shown to other apps through Android Auto and media controls), and forgotten when logging out. |

Single sign-on, pictures of artists, scrobbling and missing albums require the [be-nj/polaris](https://github.com/be-nj/polaris) server; everything else works with any Polaris server.

This fork is not published on Google Play or F-Droid, and uses the same application ID as the official app: uninstall the official app before installing it. Its builds are not signed with the certificate below.

### Download

Every change to `master` is published as a signed APK: [latest release](https://github.com/be-nj/polaris-android/releases/latest), direct link to the file: `https://github.com/be-nj/polaris-android/releases/latest/download/polaris.apk`. Releases install as updates of one another.

SHA-256 hash of the signing certificate of this fork:
```
29:F6:CB:78:C5:F1:8A:A0:C7:59:2A:A4:30:A1:08:08:58:F8:56:80:1C:AE:15:41:53:A6:3A:40:91:10:03:F1
```

### Signing setup (maintainers)

Releases are signed with a key stored in the repository secrets: `SIGNING_KEYSTORE_BASE64` (the keystore, encoded as base64), `SIGNING_KEYSTORE_PASSWORD`, `UPLOAD_KEY_ALIAS` and `UPLOAD_KEY_PASSWORD`. Without them, CI builds are signed with a debug key and no release is published. Keep a copy of the keystore and its password: without them, no update can be published to people who installed a release.

## Official app

Available for download on [Google Play Store](https://play.google.com/store/apps/details?id=agersant.polaris), [F-Droid](https://f-droid.org/packages/agersant.polaris/), or [Github Releases](https://github.com/agersant/polaris-android/releases).

SHA-256 hash of signing Certificate: 
```
DE:60:6A:19:27:D4:9F:F8:18:80:BA:E9:9B:39:11:3C:36:1F:BF:98:28:51:3F:0B:29:21:94:37:FB:C7:79:28
```

<img width="360" src="res/screenshot_album_view.png?raw=true"/>
<img width="360" src="res/screenshot_player.png?raw=true"/>
<img width="360" src="res/screenshot_notification.png?raw=true"/>
