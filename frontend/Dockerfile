# FRONTEND IMAGE: static UI served by Nginx running as a non-root user (uid 101).
FROM nginxinc/nginx-unprivileged:1.27-alpine
# Our server block replaces the default one
COPY nginx.conf /etc/nginx/conf.d/default.conf
# The UI files
COPY index.html app.js style.css /usr/share/nginx/html/
# Numeric non-root user so Kubernetes can verify "runAsNonRoot"
USER 101
EXPOSE 8080
