#!/bin/bash
# Build variant enabled Python wheels
# This script runs inside the manylinux container (via GitHub Actions container support)
#
# CPU labels are compiled from source with the -march set in the pyproject overrides.
# CUDA labels package the lib/libxgboost.so built by ops/pipeline/build-cuda.sh.

set -euo pipefail

if [[ "$#" -ne 1 ]]
then
  echo "Usage: $0 {null,x86_64_v3,x86_64_v4,cu12,cu13}"
  exit 2
fi
label="$1"

case "${label}" in
  null|x86_64_v3|x86_64_v4)
    nccl_dep="na"
    ;;
  cu12|cu13)
    nccl_dep="${label}"
    ;;
  *)
    echo "Invalid label: ${label}. Expected a label from [variant.variants]."
    exit 2
    ;;
esac

WHEEL_TAG="manylinux_2_28_$(uname -m)"
PYTHON_BIN="${PYTHON_BIN:-python3}"
# Variant support is not in a scikit-build-core release yet (scikit-build-core#1627),
# so pin the build backend to a commit through a pip constraint.
SCIKIT_BUILD_CORE="scikit-build-core @ git+https://github.com/scikit-build/scikit-build-core@3a1744f5ae3d6a04f6b754e0a458a8800ac75f57"
# Pinned repository commit, PyPI only has 0.0.0a0.
NVIDIA_PROVIDER="git+https://github.com/wheelnext/nvidia-variant-provider@ffea5d3bf372d7a3b4504b4ee295282417af767c"

set -x

# Build variant wheel
${PYTHON_BIN} -m pip install build wheel
${PYTHON_BIN} -m pip wheel --no-deps -w build/find-links "${NVIDIA_PROVIDER}"
echo "${SCIKIT_BUILD_CORE}" > build/variant-constraints.txt
${PYTHON_BIN} ops/script/pypi_variants.py --use-suffix=na --require-nccl-dep="${nccl_dep}"
# SKBUILD_VARIANT_LABEL sets variant-label and selects the matching
# [[tool.scikit-build.overrides]] entry.
PIP_FIND_LINKS="build/find-links" PIP_CONSTRAINT="build/variant-constraints.txt" \
  SKBUILD_VARIANT_LABEL="${label}" \
  ${PYTHON_BIN} -m build --wheel -o python-package/dist python-package

# auditwheel and `wheel tags` cannot parse variant filenames yet,
# so remove the label for the repair and add it back afterwards.
raw_wheel=$(ls python-package/dist/*-"${label}".whl)
unlabeled_wheel="${raw_wheel%-"${label}".whl}.whl"
mv -v "${raw_wheel}" "${unlabeled_wheel}"
auditwheel repair --only-plat --plat "${WHEEL_TAG}" "${unlabeled_wheel}" --wheel-dir wheelhouse/
${PYTHON_BIN} -m wheel tags --python-tag py3 --abi-tag none --platform "${WHEEL_TAG}" --remove \
  wheelhouse/*.whl
rm -v "${unlabeled_wheel}"
repaired_wheel=$(ls wheelhouse/*.whl)
final_wheel="python-package/dist/$(basename "${repaired_wheel}" .whl)-${label}.whl"
mv -v "${repaired_wheel}" "${final_wheel}"
