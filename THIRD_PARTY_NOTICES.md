# Third-party notices

TonoTap itself is licensed under Apache-2.0 (see `LICENSE`). It uses the work below.

## WhisperKit (argmax-oss-swift)

Source: https://github.com/argmaxinc/argmax-oss-swift
Used as a Swift package dependency for on-device transcription.

```
MIT License

Copyright (c) 2024 argmax, inc.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## swift-argument-parser

Source: https://github.com/apple/swift-argument-parser
A dependency of WhisperKit. Licensed under the Apache License 2.0 with the
Swift Runtime Library Exception. The Apache 2.0 text is the same as this
repository's `LICENSE` file; the exception text is in that project's
`LICENSE.txt`.

## LobeHub lobe-icons

Source: https://github.com/lobehub/lobe-icons
SVG path data for the provider marks in `TonoTap/Views/Shared/ProviderBrand.swift`
(path data was rewritten with separated arc flags). The Inworld mark is the
exception: it is not from lobe-icons, it was drawn for this project after
Inworld's site icon.

The MIT license below covers the icon files as LobeHub published them. It does
not grant any right in the brands themselves: see "Trademarks" below.

```
MIT License

Copyright (c) 2023 LobeHub

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Trademarks

Groq, ElevenLabs, OpenAI, Cohere, OpenRouter, Microsoft Azure, Google, Gemini
and Inworld names and logos belong to their owners. TonoTap shows them only to
identify the service you connect to with your own account. TonoTap is not
affiliated with, sponsored by, or endorsed by any of these companies.

## Speech models

On-device models are downloaded at run time from the `argmaxinc/whisperkit-coreml`
repository on Hugging Face. They are not part of this repository. Check each
model's own license there.
