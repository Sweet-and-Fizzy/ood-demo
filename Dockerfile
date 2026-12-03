FROM rockylinux/rockylinux:9

# OOD_RELEASE picks the repository: a release such as 4.2, or latest for the
# nightly builds. The newest release package in it is used. The nodejs and
# ruby module streams below are the ones 4.2 needs.
ARG OOD_RELEASE=4.2
LABEL maintainer="tdockendorf@osc.edu; johrstrom@osc.edu"

RUN repo=https://yum.osc.edu/ondemand/${OOD_RELEASE} && \
    for kind in web compute; do \
      rpm=$(curl -fsSL "$repo/" | grep -o "ondemand-release-$kind-${OOD_RELEASE}-[0-9.-]*\.el9\.noarch\.rpm" | sort -uV | tail -1) && \
      test -n "$rpm" && dnf install -y "$repo/$rpm" || exit 1; \
    done && \
    dnf clean all && rm -rf /var/cache/dnf/*

RUN dnf -y update && \
    dnf install -y dnf-utils && \
    dnf config-manager --set-enabled crb && \
    dnf -y module enable nodejs:22 ruby:3.3 && \
    dnf install -y epel-release && \
    dnf install -y procps libffi-devel python3-devel gcc && \
    dnf install -y ondemand ondemand-dex && \
    dnf install -y xz libyaml-devel turbovnc python3-websockify && \
    dnf groupinstall -y "xfce" && \
    dnf clean all && rm -rf /var/cache/dnf/*

# RUN pip3 install 'setuptools_scm<7' && \
RUN pip3 install jupyter

RUN sed -i 's|--rpm|--rpm -f --insecure|g' /etc/systemd/system/httpd.service.d/ood-portal.conf
RUN systemctl enable httpd ondemand-dex

# Mac's need this sed command
RUN sed -i 's#^CREATE_MAIL_SPOOL=yes#CREATE_MAIL_SPOOL=no#' /etc/default/useradd

RUN useradd jesse
RUN mkdir -p /var/www/ood/apps/dev/jesse && \
    ln -s /home/jesse/ondemand/dev /var/www/ood/apps/dev/jesse/gateway
RUN chmod 600 /etc/shadow

# switch to jesse to make ~/ondemand/dev
USER jesse
RUN mkdir -p /home/jesse/ondemand/dev

# switch back to root to do everything else
USER root
RUN git clone https://github.com/OSC/bc_example_jupyter.git --bare /var/git/bc_example_jupyter
RUN chown jesse:jesse /var/git/bc_example_jupyter

# A Slurm cluster, hpc, with accounting: two nodes (one with two stand-in
# GPUs), three partitions with QOS and memory defaults, and two accounts with
# two users, so the Slurm adapter's accounts, queues, cluster info and job
# history all have something real to read. The munge key and the database
# password are made on first boot. Build with --build-arg SLURM=false to leave
# it out.
ARG SLURM=true
COPY files/slurm/ /tmp/slurm/
RUN if [ "$SLURM" = true ]; then \
      dnf install -y munge slurm slurm-slurmctld slurm-slurmd slurm-slurmdbd mariadb-server openssl && \
      dnf clean all && rm -rf /var/cache/dnf/* && \
      systemd-sysusers && \
      groupadd -r -g 360 slurm && useradd -r -u 360 -g slurm -d /var/lib/slurm -s /sbin/nologin slurm && \
      groupadd -g 5714 pzs0714 && groupadd -g 5234 pas1234 && \
      usermod -aG pzs0714,pas1234 jesse && useradd -G pas1234 whimb && \
      mkdir -p /etc/slurm-hpc /var/spool/slurm-hpc/ctld /var/log/slurm-hpc /var/log/slurm && \
      chown -R slurm:slurm /var/spool/slurm-hpc /var/log/slurm-hpc /var/log/slurm && \
      cp /tmp/slurm/conf/* /etc/slurm-hpc/ && \
      cp -r /tmp/slurm/systemd/. /etc/systemd/system/ && \
      install -m 755 /tmp/slurm/bin/* /usr/local/sbin/ && \
      ln -sf /etc/slurm-hpc/slurm.conf /etc/slurm/slurm.conf && \
      systemctl enable mariadb hpc-bootstrap munge slurmdbd hpc-accounts slurmctld-hpc hpc-gpu-limit \
        slurmd-hpc@hpc-c1 slurmd-hpc@hpc-g1; \
    fi && rm -rf /tmp/slurm

COPY files/ood_portal.yml /etc/ood/config/ood_portal.yml
COPY files/clusters.d /etc/ood/config/clusters.d
RUN [ "$SLURM" = true ] || rm /etc/ood/config/clusters.d/hpc.yml
COPY files/apps /var/www/ood/apps/sys/
COPY files/config /etc/ood/config/apps/
COPY files/motd.md /etc/motd.md

COPY files/apache/00-mutex.conf /etc/httpd/conf.d/00-mutex.conf
RUN mkdir -p /run/httpd

CMD [ "/sbin/init" ]
