#!/bin/bash
set -euo pipefail
base=https://huggingface.co/FluidInference/ls-eend-coreml/resolve/28ce1b1f8ef186729df63b3886fbaae7bc10c4a1/optimized/dih3/100ms/ls_eend_dih3_100ms.mlmodelc
mkdir -p .build/Speakers.mlmodelc/{analytics,weights}
cd .build/Speakers.mlmodelc
while read -r digest file; do
    if ! echo "$digest  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
        curl --fail --silent --show-error --location --proto '=https' --connect-timeout 5 --max-time 30 "$base/$file" -o "$file.part"
        echo "$digest  $file.part" | shasum -a 256 -c -
        mv "$file.part" "$file"
    fi
done <<'CHECKSUMS'
eae41bbb03511ff0e04bb217b278b49e67a9744724c28ac2c3b1ecbb6a719544  analytics/coremldata.bin
ca07a132288cc2acbaee7e034d18c3a9d66bd5be22617b52e9e812d160268ccf  coremldata.bin
f0f4925a193fd765f54f2c9854b16ce4aaae344669d10c1bd412f498d009af6a  metadata.json
036a1b0a14ffc42e0ff66a16c955b1a79cbd95409d44c4cc571b29bbec79b86d  model.mil
0bf5dc575c0dcb1856eb21e25f401e9e45c183c663f6b6324404b650fdcdbec2  weights/weight.bin
CHECKSUMS
