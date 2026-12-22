# Timestamp fixo para builds reproduzíveis: estabiliza o installtime/tid do
# rpmdb, a compilação do akmods e o initramfs gerado pelo dracut.
# Pode ser sobrescrito com: podman build --build-arg SOURCE_DATE_EPOCH=...
ARG SOURCE_DATE_EPOCH=1764038400

# Primeiro estágio: Construção dos módulos NVIDIA (akmods)
FROM quay.io/fedora/fedora-bootc:45 AS builder

ARG SOURCE_DATE_EPOCH

# Chaves GPG oficiais do RPM Fusion (free e nonfree), versionadas em security/keys/.
# Fingerprints:
#   free:    E9A4 91A3 DE24 7814 E7E0 67EA E06F 8ECD D651 FF2E
#   nonfree: 79BD B88F 9BBF 7391 0FD4 095B 6A2A F961 9484 3C65
COPY security/keys/RPM-GPG-KEY-rpmfusion-free-fedora-45 \
     security/keys/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 \
     /tmp/RPM-GPG-KEY-rpmfusion/
COPY config/rpmfusion/ /tmp/rpmfusion/

RUN export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}" && \
    echo "10fc0a3e1a0307e8088357a31a9c5e4e3d9f9e0b01db2b03b5790d949a47f3b3  /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-free-fedora-45" | sha256sum -c - && \
    echo "7ac65a8dfeced70c8c335862b5f0696d57abac378deda34c4af78cd2220e3de6  /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45" | sha256sum -c - && \
    install -Dm644 /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-free-fedora-45 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-45 && \
    install -Dm644 /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 && \
    rpm --import /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-free-fedora-45 && \
    rpm --import /tmp/RPM-GPG-KEY-rpmfusion/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 && \
    install -d /etc/yum.repos.d && \
    install -m644 /tmp/rpmfusion/*.repo /etc/yum.repos.d/ && \
    dnf5 -y upgrade 'kernel*' --refresh && \
    KERNEL_VERSION="$(rpm -q kernel-core --queryformat '%{VERSION}-%{RELEASE}.%{ARCH}')" && \
    dnf5 -y install "kernel-devel-${KERNEL_VERSION}" && \
    dnf5 install -y akmod-nvidia-580xx xorg-x11-drv-nvidia-580xx-cuda && \
    nvver="$(rpm -q --qf '%{VERSION}' akmod-nvidia-580xx)" && \
    kmodrpm="$(find /var/cache/akmods/nvidia-580xx -maxdepth 1 \
      -name "kmod-nvidia-580xx-${KERNEL_VERSION}-${nvver}-*.rpm" -print -quit 2>/dev/null || true)" && \
    if [ -z "$kmodrpm" ]; then \
      install -d -m 0770 /run/akmods && \
      touch /tmp/akmods-start && \
      akmods --kernels "$KERNEL_VERSION" && \
      kmodrpm="$(find /var/cache/akmods/nvidia-580xx -maxdepth 1 \
        -name "kmod-nvidia-580xx-${KERNEL_VERSION}-*.rpm" -newer /tmp/akmods-start -print -quit 2>/dev/null || true)"; \
    fi && \
    if [ -z "$kmodrpm" ]; then \
      kmodrpm="$(find /var/cache/akmods/nvidia-580xx -maxdepth 1 \
        -name "kmod-nvidia-580xx-${KERNEL_VERSION}-*.rpm" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2-)"; \
    fi && \
    test -n "$kmodrpm" && \
    mkdir -p /run/kmod-out && \
    cp "$kmodrpm" /run/kmod-out/

# Segundo estágio, imagem final com driver NVIDIA 580 do RPM Fusion
FROM quay.io/fedora/fedora-bootc:45 AS final

ARG SOURCE_DATE_EPOCH

# Entradas usadas durante o build, antes dos passos pesados.
# 1) artefatos vindos do builder; 2) listas de pacotes e RPM Fusion.
COPY --from=builder /run/kmod-out/kmod-nvidia-580xx*.rpm /run/build-inputs/
COPY config/rpmfusion/ /run/build-inputs/rpmfusion/
COPY config/nvidia/nvidia_packages \
    config/packages/pacotes_necessarios \
    config/packages/pacotes_desktop \
    security/keys/RPM-GPG-KEY-rpmfusion-free-fedora-45 \
    security/keys/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 \
    /run/build-inputs/

# 1. Configuração de repositórios e instalação de Kernel Extras + NVIDIA
# rpmkeys sai com 0 também para pacote não assinado, por isso cada pacote é
# conferido individualmente. Mantido o rpm -vi --nodeps para NÃO puxar
# dependências de compilação para a imagem final (sem --nosignature).
# Só o kernel é atualizado aqui: o restante da base já é entregue pela tag
# fedora-bootc:45 (reconstruída diariamente) e um "dnf upgrade" completo
# criaria uma camada grande e volátil, que o bootc upgrade teria de baixar
# de novo a cada atualização. Atualizar o kernel mantém o módulo akmods
# alinhado ao kernel usado no estágio builder.
RUN export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}" && \
    install -Dm644 /run/build-inputs/RPM-GPG-KEY-rpmfusion-free-fedora-45 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-free-fedora-45 && \
    install -Dm644 /run/build-inputs/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 \
      /usr/share/pki/rpm-gpg/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 && \
    rpm --import /run/build-inputs/RPM-GPG-KEY-rpmfusion-free-fedora-45 && \
    rpm --import /run/build-inputs/RPM-GPG-KEY-rpmfusion-nonfree-fedora-45 && \
    install -d /etc/yum.repos.d && \
    install -m644 /run/build-inputs/rpmfusion/*.repo /etc/yum.repos.d/ && \
    dnf5 -y upgrade --refresh 'kernel*' && \
    kver="$(rpm -q kernel-core --queryformat '%{VERSION}-%{RELEASE}.%{ARCH}')" && \
    dnf5 -y install --setopt=tsflags=nodocs "kernel-modules-extra-${kver}" && \
    dnf5 download --destdir=/run/build-inputs xorg-x11-drv-nvidia-580xx xorg-x11-drv-nvidia-580xx-cuda && \
    for pkg in /run/build-inputs/xorg-x11-drv-nvidia-580xx-[0-9]*.rpm /run/build-inputs/xorg-x11-drv-nvidia-580xx-cuda-[0-9]*.rpm; do \
      LC_ALL=C rpmkeys --checksig "$pkg" | grep -q 'signatures OK' || \
        { echo "ERRO: pacote sem assinatura valida: $pkg"; exit 1; }; \
    done && \
    rpm -vi --nodeps /run/build-inputs/xorg-x11-drv-nvidia-580xx-[0-9]*.rpm /run/build-inputs/xorg-x11-drv-nvidia-580xx-cuda-[0-9]*.rpm && \
    grep -v '^#' /run/build-inputs/nvidia_packages | tr '\n' ' ' | xargs dnf5 install --setopt=tsflags=nodocs --setopt=install_weak_deps=False -y && \
    dnf5 -y install --setopt=tsflags=nodocs --setopt=install_weak_deps=False /run/build-inputs/kmod-nvidia-580xx-*.rpm && \
    rm -rf /run/build-inputs/xorg-x11-drv-nvidia-580xx-[0-9]*.rpm /run/build-inputs/xorg-x11-drv-nvidia-580xx-cuda-[0-9]*.rpm /run/build-inputs/kmod-nvidia-580xx-*.rpm && \
    dnf5 clean all && \
    rm -rf /var/lib/dnf/* /var/log/* /tmp/* /var/tmp/* && \
    find /var/cache -mindepth 1 -maxdepth 1 ! -name akmods -exec rm -rf {} +

# 2. Instalação de pacotes adicionais
RUN export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}" && \
    grep -v '^#' /run/build-inputs/pacotes_necessarios | tr '\n' ' ' | xargs dnf5 install --setopt=tsflags=nodocs -y && \
    grep -v '^#' /run/build-inputs/pacotes_desktop | tr '\n' ' ' | xargs dnf5 install --setopt=tsflags=nodocs -y && \
    dnf5 clean all && \
    rm -rfv /var/lib/dnf/* /var/log/* /tmp/* /var/tmp/*

# 3. Initramfs determinístico (após todos os pacotes e o kmod NVIDIA).
# Sem isso, o initramfs herdado da base muda a cada rebuild mesmo quando o
# kernel não muda, gerando ~140 MB de download por upgrade.
RUN export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH}" && \
    kver="$(rpm -q kernel-core --queryformat '%{VERSION}-%{RELEASE}.%{ARCH}')" && \
    dracut --force --reproducible --no-hostonly \
      --kver "$kver" "/usr/lib/modules/${kver}/initramfs.img" && \
    rm -rfv /var/log/* /tmp/* /var/tmp/*

# Configurações finais e política de assinatura.
# Ficam depois dos passos pesados para não invalidar o cache do NVIDIA/Plasma.
COPY config/ /run/build-inputs/config/
COPY security/ /run/build-inputs/security/

# 4. Isola arquivos voláteis da base em uma camada própria no rechunk.
# Eles mudam a cada rebuild da fedora-bootc (mesmo sem mudança de pacote) e,
# sem isso, invalidam a camada do initramfs (~146 MB). O rechunk
# (rpm-ostree build-chunked-oci) respeita o xattr user.component.
RUN for p in \
      /usr/lib/sysimage/rpm-ostree-base-db \
      /etc/pki/ca-trust/extracted/java/cacerts \
      /usr/share/rpm-ostree/treefile.json \
      /usr/lib/bootupd/updates/EFI.json; do \
      if [ -e "$p" ]; then \
        setfattr -n user.component -v "base-volatil" "$p" || exit 1; \
      else \
        echo "AVISO: caminho volátil não encontrado: $p"; \
      fi; \
    done

# 5. Configurações, links do sistema e política de assinatura
# Também remove o histórico do dnf5: os arquivos WAL/SHM mudam a cada build e
# invalidam uma camada inteira de ~52 MB. O bootc não usa esse histórico.
RUN test -f /run/build-inputs/security/cosign.pub || \
      { echo "ERRO: crie security/cosign.pub com 'cosign generate-key-pair'"; exit 1; } && \
    install -Dm644 /run/build-inputs/config/nvidia/10-nvidia-args.toml /usr/lib/bootc/kargs.d/10-nvidia-args.toml && \
    install -Dm644 /run/build-inputs/config/system/locale.conf /etc/locale.conf && \
    install -Dm644 /run/build-inputs/config/system/vconsole.conf /etc/vconsole.conf && \
    install -Dm644 /run/build-inputs/config/system/zram-generator.conf /etc/systemd/zram-generator.conf && \
    install -Dm644 /run/build-inputs/config/flatpak/flatpaks.preinstall /usr/share/flatpak/preinstall.d/flatpaks.preinstall && \
    install -Dm644 /run/build-inputs/config/systemd/post-install.service /usr/lib/systemd/system/post-install.service && \
    install -Dm644 /run/build-inputs/config/systemd/post-install.timer /usr/lib/systemd/system/post-install.timer && \
    install -Dm644 /run/build-inputs/security/policy.json /etc/containers/policy.json && \
    install -Dm644 /run/build-inputs/security/registries.d/ghcr.yaml /etc/containers/registries.d/ghcr.yaml && \
    install -Dm644 /run/build-inputs/security/cosign.pub /etc/pki/containers/bootc-kde.pub && \
    mkdir -vp /var/opt /var/usrlocal && \
    rm -rfv /opt /usr/local && \
    ln -vrs /var/opt /opt && \
    ln -vrs /var/usrlocal /usr/local && \
    systemctl enable post-install.timer spice-vdagentd.service && \
    systemctl mask systemd-remount-fs.service akmods-keygen@akmods-keygen.service && \
    systemctl mask malcontent-timerd.service && \
    if command -v restorecon >/dev/null 2>&1; then restorecon -RFv /etc/containers /etc/pki/containers; fi && \
    rm -f /usr/lib/sysimage/libdnf5/transaction_history.sqlite* && \
    rm -rf /run/build-inputs /var/lib/dnf/* /var/log/* /tmp/* /var/tmp/* && \
    find /var/cache -mindepth 1 -maxdepth 1 ! -name akmods -exec rm -rf {} +

# 6. Validação do bootc
RUN bootc container lint
