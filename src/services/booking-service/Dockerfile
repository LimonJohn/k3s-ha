# syntax=docker/dockerfile:1
FROM eclipse-temurin:8-jdk-alpine-3.24 AS build
WORKDIR /src
ENV MAVEN_OPTS=-Djdk.tls.client.protocols=TLSv1.2
COPY mvnw pom.xml ./
COPY .mvn ./.mvn/
RUN --mount=type=cache,target=/root/.m2 sh ./mvnw -B dependency:go-offline
COPY src ./src
RUN --mount=type=cache,target=/root/.m2 sh ./mvnw -B package -DskipTests

FROM eclipse-temurin:8-jre-alpine-3.24 AS run
WORKDIR /src
RUN addgroup -S app && adduser -S app -G app
COPY --chown=app:app --from=build /src/target/*.jar ./app.jar
USER app
ENTRYPOINT ["java", "-jar", "app.jar"]