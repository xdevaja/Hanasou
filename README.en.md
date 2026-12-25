<a name="top"></a>

![Hanasou! — Chat across languages](Documentation/Images/banner-en.png)

<h1 align="center">Hanasou!</h1>

<p align="center"><a href="https://github.com/xdevaja/Hanasou/releases/download/v1.0.0/Hanasou-1.0.0-arm64.dmg">Download Hanasou</a> · <a href="Distribution/Hanasou-Installation.pdf">Installation guide</a> · <a href="https://github.com/xdevaja/Hanasou/releases/tag/v1.0.0">Release notes</a></p>

<p align="center"><a href="README.md">Bahasa Indonesia</a> · <strong>English</strong></p>

## “Can you hear me?”

Ever been on a call with a friend and gotten stuck on how to say something in their language?<br>Hold <kbd>Right Option</kbd>, say it in your own language, and let go.

![You say “Hey, can you hear me?” and Hanasou! shows “もしもし、声ちゃんと聞こえる？” with the romaji “Moshimoshi, koe chanto kikoeru?”](Documentation/Images/demo-en.png)

You can read the translation aloud without switching apps.

[Features](#features) · [Installation](#installation) · [Setup](#first-time-setup) · [Shortcuts](#shortcuts) · [FAQ](#faq)

## Features

Hanasou! is a free translation app that lives in your Mac’s menu bar. Speak or type a message and the translation pops up over the app you’re using.

- **Read Japanese in romaji.** Still learning to read Japanese? Follow the pronunciation in Latin letters below the translation. You can put romaji on top if you prefer.
- **Match the conversation.** Use a casual preset with friends, then switch to a more polite one when you need it.
- **Check what Hanasou! heard.** Turn on the optional transcript to spot misheard words below the translation. You can also review and edit the transcript before translating.
- **Bring back a translation.** Missed the popup? Press <kbd>Left Option</kbd> + <kbd>R</kbd> to see the last result again.

**Which languages can I use?** Choose from Indonesian, Japanese, English, Korean, Mandarin, Spanish, French, German, Thai, Vietnamese, and Portuguese.

## Installation

You’ll need a Mac with **Apple silicon** (M1 or later) running **macOS 14 Sonoma** or later.

1. Download Hanasou! 1.0 and open the DMG.
2. Drag **Hanasou!** into **Applications**.
3. Open Hanasou! from your Applications folder.

<p align="center"><img src="Documentation/Images/installer.png" width="468" alt="Drag Hanasou! into Applications in Finder"></p>

Upgrading from Beta 1? Quit Hanasou! first, then replace the existing app in Finder. Your settings and history carry over.

Apple hasn’t notarized this release yet. If macOS can’t verify the app, follow the steps in the [installation guide](Distribution/Hanasou-Installation.pdf).

## First-time setup

Choose the app language, then pick the language you’ll speak or type in and the language you want to translate into. To try the example above, choose **English → Japanese**.

### 1. Choose a translation service

For quick translations during a call, start with **Groq**. To translate offline, choose **Ollama**.

| Service | Cost | How to get started |
| --- | --- | --- |
| **Groq (cloud)** | Limited free tier | [Create a Groq API key](https://console.groq.com/keys). Click **Connect Groq…**, paste your key, choose a model, then click **Save & Use**. |
| **Google Gemini (cloud)** | Limited free tier | Create an API key in [Google AI Studio](https://aistudio.google.com/apikey). Click **Connect Google Gemini…**, paste your key, then click **Test & Continue**. |
| **Ollama (offline)** | Free | Install and open [Ollama](https://ollama.com/download/mac). Click **Manage Models…** to download the recommended model (about 2.5 GB). |

Free usage limits vary by service, model, and account. Already use Cloudflare or OpenRouter? Choose **Other Provider…**. You can also add a service that supports the OpenAI API.

### 2. Speak or type?

- **WhisperKit** can detect the language you’re speaking automatically. The model download is 648.4 MB.
- **Apple Speech** is available on macOS 26 or later. Choose a supported input language and download its model if prompted.
- Choose **Typing only** to get started without downloading a speech model.

<p align="center">
  <img src="Documentation/Images/translation-en.png" width="48%" alt="Translation service choices">
  <img src="Documentation/Images/voice-en.png" width="48%" alt="Voice input and typing options">
</p>

### 3. Try your first translation

Click **Start Translating**. Type *“Give me a second.”* and press <kbd>Return</kbd>. To try speaking, press <kbd>Esc</kbd> to close the typing popup, then hold <kbd>Right Option</kbd> while you talk.

The first time you try voice input, macOS will ask for microphone access. After you allow it, hold <kbd>Right Option</kbd> again to start speaking.

## Shortcuts

| Action | Default shortcut |
| --- | --- |
| Translate speech | Hold <kbd>Right Option</kbd> while speaking, then release |
| Open the typing popup | Press <kbd>Left Option</kbd> + <kbd>Space</kbd> or click あ in the menu bar |
| Translate text | Press <kbd>Return</kbd> to translate or <kbd>Shift</kbd> + <kbd>Return</kbd> for a new line |
| Show the last translation | Press <kbd>Left Option</kbd> + <kbd>R</kbd> |
| Open settings | Right-click あ in the menu bar and choose **Settings…** |

Already using a shortcut in another app? Change it in **Settings → Shortcuts**. You can also set a shortcut to start and stop recording without holding a key down.

## FAQ

<details>
<summary>I opened Hanasou! Where’s the Dock icon?</summary>

Look in the menu bar at the top of your screen for a speech bubble with あ inside. Click it to type or right-click it to open the menu.

</details>

<details>
<summary>Can I use Hanasou! offline?</summary>

Yes. Use WhisperKit for speech recognition and Ollama for translation. Download both models while you’re online. If you only type, you just need the Ollama model.

</details>

<details>
<summary>How do I show the transcript below the translation?</summary>

Go to **Settings → Appearance → Popup** and turn on **Show transcript below translation**. The transcript only appears for voice input.

</details>

<details>
<summary>Can I add voice input if I chose “Typing only”?</summary>

Yes. Open **Settings → Speech** and choose WhisperKit or Apple Speech if available.

</details>

<details>
<summary>Why did my history disappear when I quit?</summary>

By default, Hanasou! clears your history when you quit. To save up to 100 recent results, turn on **Keep history after quitting** in **Settings → General**.

</details>

## Contributing

Found a bug or have an idea? [Open an issue](https://github.com/xdevaja/Hanasou/issues) and tell us about it. For bugs, include your macOS and Hanasou! versions and the steps to reproduce the problem.

Before contributing code, read the [contributing guide](CONTRIBUTING.md).

## License

Hanasou! uses the [MIT License](LICENSE). Thanks to the team behind [WhisperKit and ArgmaxCore](Vendor/WhisperKit/LICENSE). The app includes the licenses and [third-party notices](Vendor/WhisperKit/NOTICES).

---

<p align="center">
  <img src="Documentation/Images/icon.png" width="48" alt=""><br>
  <strong>Hanasou!</strong> by devaja<br>
  <a href="#top">Back to top ↑</a>
</p>
