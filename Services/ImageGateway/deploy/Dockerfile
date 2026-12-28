# The build context holds only the static binary and an empty state folder.
# scripts/image-gateway.sh image prepares it.
FROM scratch
COPY image-gateway /image-gateway
COPY --chown=65532:65532 state/ /state/
USER 65532:65532
ENV GOMEMLIMIT=400MiB
VOLUME ["/state"]
EXPOSE 8443
ENTRYPOINT ["/image-gateway"]
CMD ["serve", "-config", "/config/gateway.json"]
