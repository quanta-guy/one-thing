# Flutter and the Android SDK, about 7 GB. Usage: see README.md
FROM ghcr.io/cirruslabs/flutter:3.44.0@sha256:46691e311715845de03a3ba4753a475476936805b29431b1f00f1816981033f8
WORKDIR /w
CMD ["sh", "build.sh"]
