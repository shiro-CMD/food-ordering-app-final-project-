# DOCKERFILE: the recipe for packaging the registration service into a container
# Start from a small Linux image that already has Node.js 20
FROM node:20-alpine
# Production mode (faster, quieter libraries)
ENV NODE_ENV=production
# Work inside the /app folder in the container
WORKDIR /app
# Copy only the package files first (lets Docker cache the install step)
COPY package*.json ./
# Install exactly the versions in package-lock.json, skipping dev-only ones
RUN npm ci --omit=dev
# Now copy the rest of the code
COPY . .
# Run as a normal user instead of root (safer). Numeric id so Kubernetes can verify runAsNonRoot.
USER 1000:1000
# Document that this service uses port 8081
EXPOSE 8081
# The command that starts the service
CMD ["node", "index.js"]
