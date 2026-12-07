include ../../Makefile.omd

NAME       = grafana
CHANGELOG  = https://github.com/grafana/grafana/blob/main/CHANGELOG.md
VERSION    = 13.4.0
SRC        = $(NAME)-$(VERSION).tar.xz
GOPATH     = go
GOPKG      = 1.27
GOVERSION  = $(shell grep ^VERSION ../go-${GOPKG}/Makefile | awk '{ print $$3 }')
GOFLAGS    = -trimpath
PWD        = $(shell pwd)
GO         = export GOROOT=$(PWD)/../go-$(GOPKG)/go-$(GOVERSION) && export GOPATH=$(PWD)/$(GOPATH)/ && export PATH=$(PWD)/build_bin:$$GOROOT/bin:$$PATH && go

ifeq ($(shell uname -m),x86_64)
MACHINE=amd64
else ifeq ($(shell uname -m),aarch64)
MACHINE=arm64
else
$(error arch $(shell uname -m) not supported)
endif

GRAFANA_BUNDLED_PLUGINS = \
	prometheus:13.2.6,\
	influxdb:13.1.10,\
	grafana-postgresql-datasource:13.0.7,\
	loki:13.2.5,\
	tempo:13.4.2,\
	mssql:13.0.10,\
	mysql:13.1.4

GRAFANA_PLUGINS = \
	grafana-clock-panel:3.2.5 \
	heywesty-trafficlight-panel:1.1.0

# there is usually more space here, and /tmp is a tmpfs on most machines nowadays
export TMPDIR=/var/tmp

export GOFLAGS=-trimpath -buildvcs=false

.PHONY: skel update-plugins

build:
	tar xfJ $(SRC)
	cd $(GOPATH)/src/github.com/grafana/grafana && tar xfJ $(PWD)/public.tar.xz
	cd $(GOPATH)/src/github.com/grafana/grafana && $(GO) build -trimpath -ldflags "-X main.version=$(VERSION)" -o ./bin/linux-$(MACHINE)/grafana ./pkg/cmd/grafana
	mkdir -p ./dest/
	cd $(GOPATH)/src/github.com/grafana/grafana && \
	    ./scripts/download-catalog-plugins.sh \
	        --out $(PWD)/dest/plugins-bundled \
	        --grafana-version "$(VERSION)" \
	        --os linux \
	        --arch "$(MACHINE)" \
	        --no-default-catalog-plugins \
	        --plugins "$(GRAFANA_BUNDLED_PLUGINS)"
	install -m 755 $(GOPATH)/src/github.com/grafana/grafana/bin/linux-$(MACHINE)/grafana ./dest/grafana
	printf '#!/bin/sh\nexec "`dirname "$$0"`"/grafana cli "$$@"\n' > ./dest/grafana-cli && chmod 755 ./dest/grafana-cli
	chmod -R 777 $(GOPATH)
	rm -rf $(GOPATH)
	strip ./dest/grafana
	$(UPX) ./dest/grafana
	rm -rf /var/tmp/go-build*

install:
	mkdir -p $(DESTDIR)$(OMD_ROOT)/bin
	install -m 755 ./dest/grafana     $(DESTDIR)$(OMD_ROOT)/bin/grafana
	install -m 755 ./dest/grafana-cli $(DESTDIR)$(OMD_ROOT)/bin/grafana-cli
	mkdir -p $(DESTDIR)$(OMD_ROOT)/share/grafana
	tar xfJ public.tar.xz -C $(DESTDIR)$(OMD_ROOT)/share/grafana
	mkdir -p $(DESTDIR)$(OMD_ROOT)/share/grafana/conf
	install -m 644 defaults.ini $(DESTDIR)$(OMD_ROOT)/share/grafana/conf/
	mkdir -p $(DESTDIR)$(OMD_ROOT)/share/grafana/tools/
	cp -rp 01-grafana.yml $(DESTDIR)$(OMD_ROOT)/share/grafana/
	mkdir -p $(DESTDIR)$(OMD_ROOT)/lib/python
	mkdir -p $(DESTDIR)$(OMD_ROOT)/var/tmp
	install -m 755 grafanactl $(DESTDIR)$(OMD_ROOT)/bin/

	# Install bundled plugins
	mkdir -p $(DESTDIR)$(OMD_ROOT)/share/grafana/data
	cp -a ./dest/plugins-bundled \
	    $(DESTDIR)$(OMD_ROOT)/share/grafana/data/

	# Install external Grafana plugins
	mkdir -p $(DESTDIR)$(OMD_ROOT)/share/grafana/plugins-available
	for PLUGIN in $(GRAFANA_PLUGINS); do \
		NAME=$${PLUGIN%%:*}; \
		VERSION=$${PLUGIN##*:}; \
		unzip -q "$${NAME}-$${VERSION}.zip" \
		    -d $(DESTDIR)$(OMD_ROOT)/share/grafana/plugins-available; \
	done

skel:
	sed -i -e 's|###APACHE_MODULE_DIR###|$(APACHE_MODULE_DIR)|g' \
	       $(SKEL)/etc/apache/conf.d/grafana.conf
	# Inject the websocket upgrade flag (empty on httpd < 2.4.47) into grafana's
	# site-level ProxyPass so live/websocket connections reach the grafana binary.
	sed -i -e 's|###WS_UPGRADE###|$(APACHE_WS_UPGRADE)|g' \
	       $(SKEL)/etc/apache/conf.d/grafana.conf
	mkdir -p $(SKEL)/var/grafana/plugins
	for PLUGIN in $$(cd $(DESTDIR)$(OMD_ROOT)/share/grafana/plugins-available && ls -1); do \
		ln -sfn ../../../share/grafana/plugins-available/$$PLUGIN $(SKEL)/var/grafana/plugins/$$PLUGIN; \
	done

clean:
	[ ! -e $(GOPATH) ] || chmod -R 777 $(GOPATH)
	rm -rf $(GOPATH)
	rm -rf dest

upstream: public package plugins

package:
	mkdir -p $(GOPATH)/src/github.com/grafana/
	cd $(GOPATH)/src/github.com/grafana && \
		git clone --depth=1 --branch="v$(VERSION)" https://github.com/grafana/grafana.git
	echo "run make gen-go"
	cd $(GOPATH)/src/github.com/grafana/grafana && \
		export GOROOT=$(PWD)/../go-$(GOPKG)/go-$(GOVERSION); \
		export GOPATH=$(PWD)/$(GOPATH)/; \
		export PATH=$$GOROOT/bin:$$PATH; \
		make gen-go
	# clean up to reduce dependencies
	find $(GOPATH)/src/github.com/grafana/grafana -type f | grep _test.go | xargs -r rm -f
	rm -f $(GOPATH)/src/github.com/grafana/grafana/pkg/build/cmd/e2e*
	cd $(GOPATH)/src/github.com/grafana/grafana && \
		$(GO) mod tidy
	rm -rf $(GOPATH)/src/github.com/grafana/grafana/scripts/go/bin
	rm -f $(GOPATH)/src/github.com/grafana/grafana/yarn.lock
	rm -rf $(GOPATH)/src/github.com/grafana/grafana/.yarn
	rm -rf $(GOPATH)/src/github.com/grafana/grafana/docs
	rm -rf $(GOPATH)/src/github.com/grafana/grafana/public
	find $(GOPATH) -type d -name dockerenv | xargs -r rm -rf
	echo "packaging"
	rm -f grafana-*.tar.xz
	XZ_OPT=-8 tar cfJ $(SRC) --exclude=.git $(GOPATH)/src/
	$(MAKE) clean

public:
	test -f grafana-$(VERSION).linux-amd64.tar.gz || wget https://dl.grafana.com/oss/release/grafana-$(VERSION).linux-amd64.tar.gz
	tar zxf grafana-$(VERSION).linux-amd64.tar.gz
	# clean up
	rm -rf grafana-*/public/test
	rm -rf grafana-*/public/sass
	find grafana-*/public/ -type f | grep -E '\.(ts|tsx)$$' | xargs -r rm -f
	rm -rf grafana-*/public/build-swagger
	find grafana-*/public/ -type f | grep '.map$$' | xargs -r rm -f
	find grafana-*/public/ -type d -name demo | xargs -r rm -rf
	cd grafana-*/. && XZ_OPT=-8 tar cfJ ../public.tar.xz public
	rm grafana-$(VERSION).linux-amd64.tar.gz
	rm -rf grafana-*/
	wget "https://raw.githubusercontent.com/grafana/grafana/v$(VERSION)/conf/defaults.ini" -O defaults.ini

update-plugins:
	@set -eu; \
	UPDATES=$$(mktemp); \
	trap 'rm -f "$$UPDATES"' EXIT HUP INT TERM; \
	for PLUGIN in $(GRAFANA_BUNDLED_PLUGINS) $(GRAFANA_PLUGINS); do \
		PLUGIN=$${PLUGIN%,}; \
		NAME=$${PLUGIN%%:*}; \
		VERSION=$$(wget -qO- "https://grafana.com/api/plugins/$$NAME" | \
			python3 -c 'import json, re, sys; v = json.load(sys.stdin)["version"]; print(v) if re.fullmatch(r"[0-9][0-9A-Za-z.+-]*", v) else sys.exit("Invalid plugin version")'); \
		if [ "$${PLUGIN##*:}" != "$$VERSION" ]; then \
			printf '%s: %s -> %s\n' "$$NAME" "$${PLUGIN##*:}" "$$VERSION"; \
			printf 's|%s:[^[:space:],]*|%s:%s|g\n' "$$NAME" "$$NAME" "$$VERSION" >> "$$UPDATES"; \
		fi; \
	done; \
	if [ -s "$$UPDATES" ]; then \
		sed -i -f "$$UPDATES" Makefile; \
		$(MAKE) plugins; \
	fi

plugins:
	set -e; for PLUGIN in $(GRAFANA_PLUGINS); do \
		NAME=$${PLUGIN%%:*}; \
		VERSION=$${PLUGIN##*:}; \
		FILE="$${NAME}-$${VERSION}.zip"; \
		if [ ! -f "$$FILE" ]; then \
			rm -f "$$FILE.tmp"; \
			wget -O "$$FILE.tmp" \
			    "https://grafana.com/api/plugins/$${NAME}/versions/$${VERSION}/download"; \
			mv "$$FILE.tmp" "$$FILE"; \
		fi; \
		find . -maxdepth 1 -type f -name "$${NAME}-*.zip" ! -name "$$FILE" -delete; \
	done

# DO NOT TOUCH defaults.ini, update grafana.ini in skel instead
