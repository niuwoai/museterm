FROM nginx:stable-alpine@sha256:83cc137be6094da4a311e2882a048eb15d463ff06250f4c05dd611d27468bdce
ENV PORT=8080
COPY default.conf.template /etc/nginx/templates/default.conf.template
COPY public/ /srv/site/
EXPOSE 8080
