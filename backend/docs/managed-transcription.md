# Managed cloud transcription

`backend/config/transcription_models.py` owns the active managed ASR model
identifiers, endpoints, deadlines and polling interval. Change the three model
fields there; chat configuration does not select speech models.

| Input | Model | Adapter |
| --- | --- | --- |
| App's small audio chunks | `qwen3-asr-flash` | OpenAI-compatible chat input_audio |
| Live recordings and PTT | `qwen3-asr-flash-realtime` | Qwen ASR realtime WebSocket |
| Audio URLs, long audio, timestamped recognition | `qwen3-asr-flash-filetrans` | Submit task, poll, download JSON |

Managed Qwen selection is the default. `OMI_STT_PROVIDER=legacy` explicitly
restores the pre-existing provider routing. Offline harness execution retains
its existing offline contract. Qwen failures never select an old cloud vendor.

## Credentials and storage

Set `QWEN_ASR_API_KEY` in `backend/.env.local-dev` or the deployment's secret
environment. `DASHSCOPE_API_KEY` is an alternative credential name. Use the key
issued for the configured service; the chat gateway key is never reused.
The default origin is the Qianwen service supplied for this installation.
`QWEN_ASR_ORIGIN` overrides it; exact endpoint overrides are available through
`QWEN_ASR_CHAT_URL`, `QWEN_ASR_SUBMIT_URL`, `QWEN_ASR_TASKS_URL` and
`QWEN_ASR_REALTIME_URL`. A gateway must support these protocols separately.
No live gateway compatibility check has been completed without credentials.

Filetrans requires an audio URL the provider can fetch. Byte inputs needing
timestamps are staged in the existing temporal audio bucket using a signed
URL, with cleanup scheduled after the task deadline. The source recording is
preserved. Local-only harness storage, localhost and private addresses cannot
serve this purpose. Configure publicly reachable signed audio storage before
using filetrans; the adapter reports a configuration failure otherwise.
Short chunk recognition does not need external storage.

Short recognition returns the uploaded recording's span, with no invented
word alignment. Filetrans preserves returned word or sentence timestamps.
Realtime recognition uses server VAD's item start/end timestamps. These models
do not provide the old providers' speaker labels; labels remain unknown.
Existing speaker-embedding/diarization services remain separate.

## Entrypoints

- `/v1/stt/local-binding` advertises the centrally selected short-audio model;
  its authenticated `/transcribe` endpoint keeps the existing mobile shape.
- `/v1/stt/transcribe` keeps authentication, admission, concurrency and usage
  accounting while dispatching managed uploads to Qwen.
- Chat audio, voice-message transcription, sync and sample validation use the
  shared prerecorded selection. The sample validator already used the generic
  dispatcher through a historical Deepgram-named import; that alias is removed.
- `/v4/listen`, `/v4/web/listen` and
  `/v2/voice-message/transcribe-stream` select the Qwen realtime adapter.
- Newly admitted batch provider jobs name Qwen in their frozen route policy.
  Existing in-flight jobs retain their stamped provider identity. Recovery
  and shadow recognition use the same managed selection. Qwen has no configured
  independent second vendor; errors stay errors and retain audio custody.

## Separate client contracts

User-selected BYOK/custom providers, SDK examples and offline Whisper, Apple
Speech and FluidAudio engines retain their existing configuration.
OpenAI realtime **voice conversations** still configure Whisper input
transcription inside that provider's session on macOS and Windows. Qwen ASR
cannot be substituted as a model name in those sessions; moving this feature
requires a separate ASR connection and client conversation-event integration.
These three client session configurations are outside the shared backend ASR
dispatcher and have not been migrated by this change.

## Protocol sources and verification

- Alibaba Model Studio: `https://help.aliyun.com/zh/model-studio/qwen-asr-api-reference`
- Realtime client events: `https://help.aliyun.com/zh/model-studio/qwen-asr-realtime-client-events`
- Realtime server events: `https://help.aliyun.com/zh/model-studio/qwen-asr-realtime-server-events`

Syntax and static name checks are distinct from provider/device verification.
No test suite, frontend build, deployment or device run is part of this change.
