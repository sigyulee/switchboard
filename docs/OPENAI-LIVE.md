# OpenAI Live voice agent

Switchboard offers two call routes: the existing external app and an opt-in direct OpenAI voice agent.
The OpenAI path uses the [Live primary WebSocket](https://developers.openai.com/api/docs/guides/voice-websockets),
not the similarly named Realtime API. The built-in prompt is for a general bilingual voice agent.
This mode does not delegate to any external tools or claim those actions.

## Design review

| Area reviewed | Decision |
| --- | --- |
| Configuration and first run | Group caller and agent readiness near Start; expose cloud mode, missing key and recording-independent cloud consent before connecting. Keep driver and caller input guidance accessible. |
| Audio, recording and transcript | Keep network work off the audio queue; bound input/output buffering; reuse the existing caller/reply devices, playback monitoring, recording timeline and on-device transcription. Do not tap an external agent in API mode. |
| Pause, failure and shutdown | Stop streaming on pause/end and report connection failure without including service bodies or credentials. No automatic retry after transport failure. Manual resume starts a fresh remote context. |
| Library and recovery | No saved-session schema change. Existing draft recovery, recording locations and playback remain local. |
| Packaging and accessibility | Keep the existing driver installer and accessibility controls. A clean physical Mac still needs live route, layout, keyboard and VoiceOver testing before release. |

The key is supplied by the owner of this local installation. Do not bundle or distribute an organization’s key.
For a centrally managed deployment, use a backend that keeps the shared API credential off end-user devices.
Switchboard requests no Live session storage; OpenAI's platform data controls still apply.
A transport cutoff prioritizes stopping audio and does not retrieve final session usage.
Confirm the OpenAI API project has billing and access to the requested model, independent of ChatGPT.

## Acceptance checklist

Use synthetic speech and an authorized test call, not a real caller's data.

1. Launch with no key. The external app flow still works. Select OpenAI, confirm missing-key state,
   save the key, verify it is not printed or shown, and verify canceling the cloud consent starts no socket.
2. Connect with caller output **Caller → Switchboard**, caller microphone **Agent → Caller**,
   and headphones for monitoring. Confirm the caller hears the OpenAI reply and no external agent
   is captured or fed. Test a Korean utterance followed by an English reference number.
3. Confirm separate caller/agent waveform and local transcript, and replay a saved recording.
   Disabling local recording does not disable the explicit cloud route.
4. Pause or end during audio output and check that both directions stop. Resume and confirm a new
   remote session. Disconnect the caller or change the audio device and verify the UI and recording.
5. Try an invalid key, a disconnected network and an unsupported project; no raw server error or key
   should appear. Check keyboard controls and VoiceOver announcements in Korean and English.

The regression script checks the startup and audio event JSON and PCM encoding/decoding with no credentials.
Successful live API access, Core Audio routing, and physical-device behavior are separate test outcomes.
