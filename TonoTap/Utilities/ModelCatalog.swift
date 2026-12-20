import Foundation

/// Friendly display names and one-line descriptions for raw provider model IDs,
/// so pickers can show "Whisper Large v3 · Most accurate" instead of
/// "whisper-large-v3". Unknown IDs fall back to the raw string.
enum ModelCatalog {
    struct Entry {
        let nameEN: String
        let nameAR: String
        let hintEN: String
        let hintAR: String
    }

    private static let entries: [String: Entry] = [
        // Groq
        "whisper-large-v3": Entry(
            nameEN: "Whisper Large v3",
            nameAR: "ويسبر الكبير v3",
            hintEN: "Most accurate · best for Arabic",
            hintAR: "الأدق · الأفضل للعربية"
        ),
        "whisper-large-v3-turbo": Entry(
            nameEN: "Whisper Large v3 Turbo",
            nameAR: "ويسبر التيربو v3",
            hintEN: "Faster and cheaper · slightly lower accuracy",
            hintAR: "أسرع وأرخص · دقة أقل قليلاً"
        ),
        // Groq chat (AI post-processing)
        "openai/gpt-oss-120b": Entry(
            nameEN: "GPT-OSS 120B",
            nameAR: "GPT-OSS 120B",
            hintEN: "Keeps dialect · best translation in tests",
            hintAR: "يحافظ على اللهجة · الأفضل في الترجمة في الاختبار"
        ),
        "openai/gpt-oss-20b": Entry(
            nameEN: "GPT-OSS 20B",
            nameAR: "GPT-OSS 20B",
            hintEN: "About half the price · weaker translation",
            hintAR: "بنصف السعر تقريباً · ترجمة أضعف"
        ),
        // Google Speech
        "latest_long": Entry(
            nameEN: "Latest Long",
            nameAR: "الأحدث: مقاطع طويلة",
            hintEN: "Best for dictation and long-form audio",
            hintAR: "الأفضل للإملاء والتسجيلات الطويلة"
        ),
        "latest_short": Entry(
            nameEN: "Latest Short",
            nameAR: "الأحدث: مقاطع قصيرة",
            hintEN: "Optimized for short utterances",
            hintAR: "مُحسَّن للجمل القصيرة"
        ),
        "command_and_search": Entry(
            nameEN: "Command & Search",
            nameAR: "أوامر وبحث",
            hintEN: "Short voice commands and queries",
            hintAR: "أوامر صوتية واستعلامات قصيرة"
        ),
        // ElevenLabs
        "scribe_v3": Entry(
            nameEN: "Scribe v3",
            nameAR: "سكرايب v3",
            hintEN: "Newest (Nov 2026) · fewer errors than v2 · cheaper",
            hintAR: "الأحدث (نوفمبر 2026) · أخطاء أقل من v2 · أرخص"
        ),
        "scribe_v2": Entry(
            nameEN: "Scribe v2",
            nameAR: "سكرايب v2",
            hintEN: "Previous generation · strong Egyptian dialect",
            hintAR: "الجيل السابق · قوي في اللهجة المصرية"
        ),
        "scribe_v1": Entry(
            nameEN: "Scribe v1",
            nameAR: "سكرايب v1",
            hintEN: "Deprecated by ElevenLabs · use Scribe v3",
            hintAR: "أوقفته ElevenLabs · استخدم سكرايب v3"
        ),
        // OpenAI
        "gpt-transcribe": Entry(
            nameEN: "GPT Transcribe",
            nameAR: "GPT ترانسكرايب",
            hintEN: "Newest and most accurate OpenAI STT · supports prompts",
            hintAR: "أحدث وأدق موديلات OpenAI · يدعم البرومبت"
        ),
        "gpt-4o-transcribe": Entry(
            nameEN: "GPT-4o Transcribe",
            nameAR: "GPT-4o ترانسكرايب",
            hintEN: "Shuts down Feb 26, 2027 · switch to GPT Transcribe",
            hintAR: "يتوقف في 26 فبراير 2027 · انتقل إلى GPT ترانسكرايب"
        ),
        "gpt-4o-mini-transcribe": Entry(
            nameEN: "GPT-4o mini Transcribe",
            nameAR: "GPT-4o ميني",
            hintEN: "Shuts down Feb 26, 2027 · switch to GPT Transcribe",
            hintAR: "يتوقف في 26 فبراير 2027 · انتقل إلى GPT ترانسكرايب"
        ),
        "whisper-1": Entry(
            nameEN: "Whisper v2 (whisper-1)",
            nameAR: "ويسبر v2",
            hintEN: "Shuts down Feb 26, 2027 · switch to GPT Transcribe",
            hintAR: "يتوقف في 26 فبراير 2027 · انتقل إلى GPT ترانسكرايب"
        ),
        // Cohere
        "cohere-transcribe-2.0": Entry(
            nameEN: "Cohere Transcribe 2",
            nameAR: "Cohere Transcribe 2",
            hintEN: "Cohere's current model · Arabic and English",
            hintAR: "موديل Cohere الحالي · عربي وإنجليزي"
        ),
        "cohere-transcribe-arabic-07-2026": Entry(
            nameEN: "Cohere Transcribe Arabic (previous)",
            nameAR: "Cohere Transcribe Arabic (سابق)",
            hintEN: "Arabic-specialized · kept for rollback",
            hintAR: "متخصص للعربية · باقٍ للرجوع إليه"
        ),
        // Azure (hints reflect a live Arabic test, Oct 2026)
        "whisper": Entry(
            nameEN: "Whisper",
            nameAR: "Whisper",
            hintEN: "Azure deployment of whisper-1 · good Arabic, no punctuation",
            hintAR: "نسخة Azure من whisper-1 · عربية جيدة بدون ترقيم"
        ),
        "gpt-4o-transcribe-diarize": Entry(
            nameEN: "GPT-4o Transcribe Diarize",
            nameAR: "GPT-4o Transcribe Diarize",
            hintEN: "Separates speakers · slower (about 5 s)",
            hintAR: "يفصل بين المتحدثين · أبطأ (حوالي 5 ثوانٍ)"
        ),
        "MAI-Transcribe-2.5": Entry(
            nameEN: "MAI-Transcribe 2.5",
            nameAR: "MAI-Transcribe 2.5",
            hintEN: "Microsoft's newest · price not published yet",
            hintAR: "أحدث موديلات مايكروسوفت · السعر غير معلن بعد"
        ),
        "MAI-Transcribe-2": Entry(
            nameEN: "MAI-Transcribe 2",
            nameAR: "MAI-Transcribe 2",
            hintEN: "Microsoft's best · accurate Arabic with punctuation · auto-detect",
            hintAR: "أفضل موديلات مايكروسوفت · عربية دقيقة مع ترقيم · كشف تلقائي للغة"
        ),
        "azure-speech-standard": Entry(
            nameEN: "Azure Speech (standard)",
            nameAR: "Azure Speech (القياسي)",
            hintEN: "Fastest · dialect by locale · no punctuation · free F0 tier",
            hintAR: "الأسرع · اللهجة حسب الإعداد · بدون ترقيم · متاح في الباقة المجانية"
        ),
        // OpenRouter (hints reflect a live Arabic test, Oct 2026)
        "mistralai/voxtral-small-transcribe-3-0": Entry(
            nameEN: "Voxtral Small Transcribe 3",
            nameAR: "Voxtral Small Transcribe 3",
            hintEN: "Mistral flagship · accurate Arabic with punctuation",
            hintAR: "الموديل الرئيسي من ميسترال · عربية دقيقة مع علامات الترقيم"
        ),
        "mistralai/voxtral-mini-transcribe-3-0": Entry(
            nameEN: "Voxtral Mini Transcribe 3",
            nameAR: "Voxtral Mini Transcribe 3",
            hintEN: "Same quality as Small in tests · a bit cheaper",
            hintAR: "نفس جودة Small في الاختبار · أرخص قليلاً"
        ),
        "microsoft/mai-transcribe-2.5": Entry(
            nameEN: "Microsoft MAI-Transcribe 2.5",
            nameAR: "Microsoft MAI-Transcribe 2.5",
            hintEN: "Newest MAI · accurate Arabic with punctuation",
            hintAR: "أحدث إصدار MAI · عربية دقيقة مع علامات الترقيم"
        ),
        "microsoft/mai-transcribe-2": Entry(
            nameEN: "Microsoft MAI-Transcribe 2",
            nameAR: "Microsoft MAI-Transcribe 2",
            hintEN: "Top FLEURS score · cheapest per hour · sometimes rate-limited",
            hintAR: "الأعلى في اختبار FLEURS · الأرخص بالساعة · قد يُرفض مؤقتاً لكثرة الطلبات"
        ),
        "x-ai/grok-stt-2.0": Entry(
            nameEN: "Grok STT 2.0",
            nameAR: "Grok STT 2.0",
            hintEN: "Fast and low-cost · accurate Arabic",
            hintAR: "سريع ومنخفض التكلفة · عربية دقيقة"
        ),
        "google/gemini-3.5-transcribe": Entry(
            nameEN: "Gemini 3.5 Transcribe",
            nameAR: "Gemini 3.5 Transcribe",
            hintEN: "Google via OpenRouter · good Arabic",
            hintAR: "جوجل عبر OpenRouter · عربية جيدة"
        ),
        "elevenlabs/scribe-v2": Entry(
            nameEN: "ElevenLabs Scribe v2",
            nameAR: "ElevenLabs Scribe v2",
            hintEN: "Writes English brand names in Latin letters",
            hintAR: "يكتب أسماء العلامات الإنجليزية بحروف لاتينية"
        ),
        "assemblyai/universal-3-6-pro": Entry(
            nameEN: "AssemblyAI Universal-3.6 Pro",
            nameAR: "AssemblyAI Universal-3.6 Pro",
            hintEN: "Accurate Arabic · no punctuation",
            hintAR: "عربية دقيقة · بدون علامات ترقيم"
        ),
        "assemblyai/universal-3-5-pro": Entry(
            nameEN: "AssemblyAI Universal-3.5 Pro",
            nameAR: "AssemblyAI Universal-3.5 Pro",
            hintEN: "Previous AssemblyAI model · no punctuation",
            hintAR: "موديل AssemblyAI السابق · بدون علامات ترقيم"
        ),
        "mistralai/voxtral-small-24b-2507-stt": Entry(
            nameEN: "Voxtral Small 24B (2025)",
            nameAR: "Voxtral Small 24B (2025)",
            hintEN: "Older Voxtral · good Arabic",
            hintAR: "فوكسترال الأقدم · عربية جيدة"
        ),
        "mistralai/voxtral-mini-transcribe": Entry(
            nameEN: "Voxtral Mini Transcribe (2025)",
            nameAR: "Voxtral Mini Transcribe (2025)",
            hintEN: "Older Voxtral Mini · good Arabic",
            hintAR: "فوكسترال ميني الأقدم · عربية جيدة"
        ),
        "mistralai/voxtral-mini-3b-2507": Entry(
            nameEN: "Voxtral Mini 3B (2025)",
            nameAR: "Voxtral Mini 3B (2025)",
            hintEN: "Very cheap · a few word errors",
            hintAR: "رخيص جداً · بعض الأخطاء في الكلمات"
        ),
        "deepgram/nova-3": Entry(
            nameEN: "Deepgram Nova-3",
            nameAR: "Deepgram Nova-3",
            hintEN: "Choose a language · auto-detect fails on Arabic",
            hintAR: "حدّد اللغة · الكشف التلقائي يفشل مع العربية"
        ),
        "google/chirp-3": Entry(
            nameEN: "Google Chirp 3",
            nameAR: "Google Chirp 3",
            hintEN: "Slower and pricier · writes ه instead of ة",
            hintAR: "أبطأ وأغلى · يكتب الهاء بدل التاء المربوطة"
        ),
        "openai/whisper-large-v3": Entry(
            nameEN: "Whisper Large v3",
            nameAR: "Whisper Large v3",
            hintEN: "Open Whisper · very cheap",
            hintAR: "ويسبر المفتوح · رخيص جداً"
        ),
        "openai/whisper-large-v3-turbo": Entry(
            nameEN: "Whisper Large v3 Turbo",
            nameAR: "Whisper Large v3 Turbo",
            hintEN: "Cheapest Whisper · lower accuracy",
            hintAR: "أرخص ويسبر · دقة أقل"
        ),
        "qwen/qwen3-asr-1.7b": Entry(
            nameEN: "Qwen3 ASR 1.7B",
            nameAR: "Qwen3 ASR 1.7B",
            hintEN: "Very cheap · keeps dialect spelling · slower",
            hintAR: "رخيص جداً · يحافظ على كتابة اللهجة · أبطأ"
        ),
        "qwen/qwen3-asr-0.6b": Entry(
            nameEN: "Qwen3 ASR 0.6B",
            nameAR: "Qwen3 ASR 0.6B",
            hintEN: "Cheapest · more word errors",
            hintAR: "الأرخص · أخطاء أكثر في الكلمات"
        ),
        "fish-audio/transcribe-1": Entry(
            nameEN: "Fish Audio Transcribe 1",
            nameAR: "Fish Audio Transcribe 1",
            hintEN: "Keeps dialect spelling",
            hintAR: "يحافظ على كتابة اللهجة"
        ),
        "meta/muse-voice-transcribe-1.0": Entry(
            nameEN: "Meta Muse Voice Transcribe 1.0",
            nameAR: "Meta Muse Voice Transcribe 1.0",
            hintEN: "Made for push-to-talk · some repeated words",
            hintAR: "مصمم للضغط والتحدث · يكرر بعض الكلمات"
        ),
        "nvidia/nemotron-3.5-asr-streaming-multilingual-0.6b": Entry(
            nameEN: "NVIDIA Nemotron 3.5 ASR",
            nameAR: "NVIDIA Nemotron 3.5 ASR",
            hintEN: "Cheapest · more word errors",
            hintAR: "الأرخص · أخطاء أكثر في الكلمات"
        ),
        "nvidia/nemotron-3.5-transcribe": Entry(
            nameEN: "NVIDIA Nemotron 3.5 Transcribe",
            nameAR: "NVIDIA Nemotron 3.5 Transcribe",
            hintEN: "Open-weight · low cost · misses English words in Arabic",
            hintAR: "مفتوح المصدر · منخفض التكلفة · يخطئ في الكلمات الإنجليزية وسط العربي"
        ),
        "elevenlabs/scribe-v2-medical": Entry(
            nameEN: "ElevenLabs Scribe v2 Medical",
            nameAR: "ElevenLabs Scribe v2 Medical",
            hintEN: "Tuned for medical terms",
            hintAR: "مضبوط للمصطلحات الطبية"
        ),
        // Inworld
        "inworld/inworld-stt-1": Entry(
            nameEN: "Inworld STT v1",
            nameAR: "إنوورلد STT الإصدار 1",
            hintEN: "Streaming · auto language detection",
            hintAR: "بثّ مباشر · كشف تلقائي للغة"
        ),
        // Gemini
        GeminiMicrophoneModel.standard.rawValue: Entry(
            nameEN: "Gemini Transcribe 1",
            nameAR: "جيميناي ترانسكرايب 1",
            hintEN: "Recorded audio · vocabulary & diarization",
            hintAR: "صوت مسجل · مفردات وتقسيم متحدثين"
        ),
        GeminiMicrophoneModel.live.rawValue: Entry(
            nameEN: "Gemini Transcribe Live 1",
            nameAR: "جيميناي ترانسكرايب مباشر 1",
            hintEN: "Live microphone streaming · low-latency interim text",
            hintAR: "بث مباشر للمايك · نص أولي بزمن منخفض"
        ),
        GeminiMicrophoneModel.legacyRecordedModelID: Entry(
            nameEN: "Gemini 3.5 Transcribe (previous)",
            nameAR: "جيميناي 3.5 ترانسكرايب (سابق)",
            hintEN: "Previous generation · kept for History replay",
            hintAR: "الجيل السابق · لإعادة تفريغ السجل"
        ),
    ]

    /// Display name for a model ID in the current UI language.
    static func displayName(for id: String) -> String {
        guard let e = entries[id] else { return id }
        return L10n.t(e.nameEN, e.nameAR)
    }

    /// Short descriptive hint for a model ID, or nil if unknown.
    static func hint(for id: String) -> String? {
        guard let e = entries[id] else { return nil }
        return L10n.t(e.hintEN, e.hintAR)
    }
}

extension ProviderDescriptor {
    /// UI-language-aware tagline (the registry's `tagline` stays English).
    var localizedTagline: String {
        switch id {
        case "groq":
            L10n.t(tagline, "استدلال فائق السرعة · باقة مجانية متاحة")
        case "google":
            L10n.t(tagline, "دعم لغات واسع · يراعي اللهجات")
        case "inworld":
            L10n.t(tagline, "تفريغ سحابي سريع · لغة تلقائية · بصمة صوت")
        case "elevenlabs":
            L10n.t(tagline, "المتصدّر قياسياً في العربية · يدعم اللهجة المصرية")
        case "openai":
            L10n.t(tagline, "GPT ترانسكرايب · يدعم البرومبت · 99+ لغة")
        case "cohere":
            L10n.t(tagline, "Transcribe 2 · لهجات عربية · يدعم الإنجليزية")
        case "azure-openai":
            L10n.t(tagline, "GPT Transcribe على مورد Azure الخاص بك · من رصيد Azure")
        case "azure-speech":
            L10n.t(tagline, "MAI-Transcribe 2 وتفريغ Azure · لهجات عربية · من رصيد Azure")
        case "openrouter":
            L10n.t(tagline, "مفتاح واحد لـ 23 موديلاً · Voxtral وMAI وGrok وAssemblyAI")
        case "google-gemini":
            L10n.t(tagline, "جيميناي ترانسكرايب 1 · مفردات وتقسيم متحدثين")
        default:
            tagline
        }
    }
}
