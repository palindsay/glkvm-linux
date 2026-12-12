# Canonical entry points so CI and reviewers have one command per gate.
.PHONY: verify format analyze test goldens build integration discovery-smoke package clean

verify:            ## full gate: format, analyzers, tests, discovery, integration, build, launch
	./tool/verify.sh

format:
	dart format --output=none --set-exit-if-changed packages/kvm_core apps/glkvm

analyze:
	cd packages/kvm_core && dart analyze
	cd apps/glkvm && flutter analyze --no-fatal-infos

test:
	cd packages/kvm_core && dart test
	cd apps/glkvm && flutter test

goldens:           ## regenerate visual-regression goldens after an intentional UI change
	cd apps/glkvm && flutter test test/golden_test.dart --update-goldens

integration:
	Xvfb :97 -screen 0 1280x800x24 & \
	XVFB=$$!; sleep 2; \
	cd apps/glkvm && DISPLAY=:97 flutter test integration_test/hid_channel_test.dart -d linux; \
	kill $$XVFB

discovery-smoke:
	cd apps/glkvm && dart run tool/fake_device.dart --port 8091 & \
	FAKE=$$!; sleep 2; \
	dart run apps/glkvm/tool/discover.dart --http --port 8091 --subnet 127.0.0.1/32 --no-mdns; \
	kill $$FAKE

build:
	cd apps/glkvm && flutter build linux --release

package:
	./tool/package.sh

clean:
	cd apps/glkvm && flutter clean
	cd packages/kvm_core && rm -rf coverage
	rm -rf dist
