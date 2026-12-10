include ../../Makefile.omd

.PHONY: skel

NAME       = blackbox_exporter
VERSION    = 0.30.0
BRANCH     = master
SRC        = $(NAME)-$(VERSION).tar.xz
GOPKG      = 1.27
GOVERSION  = $(shell grep ^VERSION ../go-${GOPKG}/Makefile | awk '{ print $$3 }')
PWD        = $(shell pwd)
GOROOT     = $(PWD)/../go-$(GOPKG)/go-$(GOVERSION)
DATE       = $(shell date -u '+%FT%TZ')
LDFLAGS    = "\
-X github.com/prometheus//common/version.Version=$(VERSION) \
-X github.com/prometheus//common/version.Revision=release-tar-ball \
-X github.com/prometheus//common/version.Branch=$(BRANCH) \
-X github.com/prometheus//common/version.BuildUser=OMD-Labs \
-X github.com/prometheus//common/version.BuildDate=$(DATE) \
-s -w \
"

build:
	tar zxf $(SRC)
	mkdir -p $(NAME)-$(VERSION)/build
	cd $(NAME)-$(VERSION) && \
		$(GOROOT)/bin/go build -mod=vendor -trimpath -ldflags $(LDFLAGS) -o build/$(NAME) github.com/prometheus/$(NAME)
	mkdir -p ./dest/bin
	install -m 755 $(NAME)-$(VERSION)/build/$(NAME) ./dest/bin/
	strip dest/bin/*
	$(UPX) ./dest/bin/*
	cp $(NAME)-$(VERSION)/blackbox.yml ./dest/
	rm -rf $(NAME)-$(VERSION)

install:
	mkdir -p $(DESTDIR)$(OMD_ROOT)/bin
	install -m 755 ./dest/bin/* $(DESTDIR)$(OMD_ROOT)/bin

skel:
	mkdir -p $(SKEL)/etc/$(NAME)
	cp ./dest/blackbox.yml $(SKEL)/etc/$(NAME)

clean:
	rm -rf ./dest/
	rm -rf $(NAME)-$(VERSION)

package: clean
	curl -fLo $(NAME)-$(VERSION).tar.gz https://github.com/prometheus/$(NAME)/archive/v$(VERSION).tar.gz
	tar xf $(NAME)-$(VERSION).tar.gz
	cd $(NAME)-$(VERSION) && env PATH=$(GOROOT)/bin:$(PATH) go mod vendor
	XZ_OPT=-8 tar cJf $(NAME)-$(VERSION).tar.xz $(NAME)-$(VERSION)
	rm -r $(NAME)-$(VERSION) $(NAME)-$(VERSION).tar.gz
