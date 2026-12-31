# win7ctl: build the Java HID helper (VirtualBox 7.0 XPCOM bindings) and install the CLI
JAR ?= /usr/lib/virtualbox/sdk/bindings/xpcom/java/vboxjxpcom.jar
build/VBoxHid.class: java/VBoxHid.java
	mkdir -p build
	javac --release 8 -nowarn -cp $(JAR) -d build $<
install: build/VBoxHid.class
	chmod +x win7ctl
	mkdir -p $(HOME)/.local/bin && ln -sf $(CURDIR)/win7ctl $(HOME)/.local/bin/win7ctl
