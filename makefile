# imanage コマンドのビルドとインストール
# アプリ（app/Imanage）の Core・Models をそのまま使う。Xcode が必要。
# タグの名前はシェルに渡るので、使える文字だけのものに限る（それ以外と、タグが無いときは unknown）
VERSION := $(shell git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null | sed 's/^v//' | grep -E '^[0-9A-Za-z.+_-]+$$' || echo unknown)
OUT     := dist/imanage-$(VERSION)
BIN_DIR := $(HOME)/.local/bin
SOURCES := $(shell find app/Imanage/Core app/Imanage/Models app/ImanageCLI -name '*.swift' ! -name SecurityScope.swift)
STRINGS := app/Imanage/Resources/Localizable.xcstrings

.PHONY: all build install clean

all: build install

# 文言（ja.lproj・en.lproj）は実行ファイルの隣に置く
build:
	@mkdir -p "$(OUT)" build
	@echo 'let imanageVersion = "$(VERSION)"' > build/Version.swift
	xcrun swiftc -O -swift-version 6 -target $(shell uname -m)-apple-macos26.0 -module-name imanage \
		-o "$(OUT)/imanage" $(SOURCES) build/Version.swift
	xcrun xcstringstool compile --output-directory "$(OUT)" $(STRINGS)
	@echo "ビルドしました: $(OUT)/imanage"

install:
	@mkdir -p "$(BIN_DIR)"
	ln -sfn "$(abspath $(OUT))/imanage" "$(BIN_DIR)/imanage"
	@echo "インストールしました: $(BIN_DIR)/imanage"

# 作ったものはゴミ箱へ（brew install trash）
clean:
	@for d in build dist; do if [ -e $$d ]; then trash $$d; fi; done
