# FFmpegNotes

FFmpeg 快捷操作记录本（Objective-C/UIKit）。Bundle ID `com.jack.ffmpegnotes`。

云端编译：GitHub Actions macos-latest 官方 Xcode/SDK 跑 `bash build.sh`，
产出未签名 `FFmpegNotes-unsigned.ipa` 并发布到 dist 分支（base64 分片），
取回拼包后自签安装。图标以 `.png.b64` 文本存放，RootViewController.m
拆 part1/part2，build.sh 构建时还原。
