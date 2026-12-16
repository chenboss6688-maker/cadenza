# Cadenza (internal name: Tempo) - a local-music player for the iPod touch 2G - 7G and iPhones (iOS 4.2.1 - 15)
#
# Built with Theos. This machine has no iOS linker, so the toolchain/bin shims
# route compiling to the host clang and armv6/armv7 linking/signing to tools/ios4ld.py.
# The arm64 slice uses a modern SDK (theos/sdks iPhoneOS15.6.sdk), ld64.lld and Procursus ldid (see DEVELOPMENT.md).
# On a machine with a real Theos iOS toolchain, delete the SDKBINPATH line.

export THEOS ?= $(HOME)/theos
SDKBINPATH = $(CURDIR)/toolchain/bin
export IOS4_SDK = $(THEOS)/sdks/iPhoneOS4.3.sdk

ARCHS = armv6 armv7 arm64
TARGET = iphone:clang:4.3:4.0
THEOS_PACKAGE_SCHEME =
FINALPACKAGE = 1
INSTALL_TARGET_PROCESSES = Tempo

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Tempo
OPUS = third_party/opus
OPUS_FILES = $(wildcard $(OPUS)/celt/*.c $(OPUS)/silk/*.c $(OPUS)/src/*.c)
# playback engine code shared by the app and the background service
APE_ROOT = third_party/monkeysaudio

APE_SHARED_FILES = \
    $(APE_ROOT)/Source/Shared/BufferIO.cpp \
    $(APE_ROOT)/Source/Shared/CharacterHelper.cpp \
    $(APE_ROOT)/Source/Shared/CircleBuffer.cpp \
    $(APE_ROOT)/Source/Shared/CPUFeatures.cpp \
    $(APE_ROOT)/Source/Shared/CRC.cpp \
    $(APE_ROOT)/Source/Shared/GlobalFunctions.cpp \
    $(APE_ROOT)/Source/Shared/MemoryIO.cpp \
    $(APE_ROOT)/Source/Shared/Semaphore.cpp \
    $(APE_ROOT)/Source/Shared/Thread.cpp \
    $(APE_ROOT)/Source/Shared/WholeFileIO.cpp \
    $(APE_ROOT)/Source/Shared/StdLibFileIO.cpp

APE_LIBRARY_FILES = \
    $(APE_ROOT)/Source/MACLib/APECompress.cpp \
    $(APE_ROOT)/Source/MACLib/APECompressCore.cpp \
    $(APE_ROOT)/Source/MACLib/APECompressCreate.cpp \
    $(APE_ROOT)/Source/MACLib/APEDecompress.cpp \
    $(APE_ROOT)/Source/MACLib/APEDecompressCore.cpp \
    $(APE_ROOT)/Source/MACLib/APEHeader.cpp \
    $(APE_ROOT)/Source/MACLib/APEInfo.cpp \
    $(APE_ROOT)/Source/MACLib/APELink.cpp \
    $(APE_ROOT)/Source/MACLib/APETag.cpp \
    $(APE_ROOT)/Source/MACLib/BitArray.cpp \
    $(APE_ROOT)/Source/MACLib/FloatTransform.cpp \
    $(APE_ROOT)/Source/MACLib/MACLib.cpp \
    $(APE_ROOT)/Source/MACLib/MACProgressHelper.cpp \
    $(APE_ROOT)/Source/MACLib/MD5.cpp \
    $(APE_ROOT)/Source/MACLib/NewPredictor.cpp \
    $(APE_ROOT)/Source/MACLib/NNFilter.cpp \
    $(APE_ROOT)/Source/MACLib/NNFilterGeneric.cpp \
    $(APE_ROOT)/Source/MACLib/NNFilterNeon.cpp \
    $(APE_ROOT)/Source/MACLib/Prepare.cpp \
    $(APE_ROOT)/Source/MACLib/UnBitArray.cpp \
    $(APE_ROOT)/Source/MACLib/UnBitArrayBase.cpp \
    $(APE_ROOT)/Source/MACLib/WAVInputSource.cpp \
    $(APE_ROOT)/Source/MACLib/Interim.cpp \
    $(APE_ROOT)/Source/MACLib/Old/NewPredictorOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/AntiPredictorOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/AntiPredictorExtraHighOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/AntiPredictorFastOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/AntiPredictorHighOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/AntiPredictorNormalOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/APEDecompressCoreOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/APEDecompressOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/UnBitArrayOld.cpp \
    $(APE_ROOT)/Source/MACLib/Old/UnMACOld.cpp

APE_FILES = $(APE_SHARED_FILES) $(APE_LIBRARY_FILES)

SHARED_FILES = src/TPEngines.m src/TPApeSource.mm src/TPPlayerCore.m src/TPIPC.m src/TPTags.m src/TPID3.m src/tp_opusfile.c src/tp_flac.c src/tp_mp4.c src/tp_eq.c $(OPUS_FILES) $(APE_FILES)
APP_FILES = $(filter-out $(SHARED_FILES),$(wildcard src/*.m))
Tempo_FILES = $(APP_FILES) $(SHARED_FILES)
Tempo_FRAMEWORKS = UIKit Foundation CoreFoundation CoreGraphics QuartzCore AudioToolbox ImageIO
Tempo_CFLAGS = -fno-objc-arc -O2 -Wall -Wno-unused-variable \
	-DHAVE_CONFIG_H -I$(OPUS) -I$(OPUS)/include -I$(OPUS)/celt -I$(OPUS)/silk -I$(OPUS)/silk/fixed -I$(OPUS)/src -Isrc -Ithird_party/dr_flac -Ithird_party/monkeysaudio/Shared -Ithird_party/monkeysaudio/Source/Shared -Ithird_party/monkeysaudio/Source/MACLib -w
Tempo_CODESIGN_FLAGS = -Sentitlements.plist
Tempo_CCFLAGS = -std=c++11
Tempo_LIBRARIES = stdc++

include $(THEOS_MAKE_PATH)/application.mk

# tempod: the background player service (launchd keeps it alive, see layout/Library/LaunchDaemons)
TOOL_NAME = tempod
tempod_FILES = daemon/main.m $(SHARED_FILES)
tempod_FRAMEWORKS = Foundation CoreFoundation AudioToolbox
tempod_INSTALL_PATH = /usr/libexec
tempod_CFLAGS = $(Tempo_CFLAGS) -Idaemon
tempod_CCFLAGS = -std=c++11
tempod_LIBRARIES = stdc++
tempod_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/tool.mk

after-install::
	install.exec "uicache >/dev/null 2>&1; killall -9 SpringBoard >/dev/null 2>&1 || true"
