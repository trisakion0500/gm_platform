import express from "express";
import { env } from "./config/env";
import router from "./routes";
import { requestLogger } from "./middleware/requestLogger";
import { errorHandler } from "./middleware/errorHandler";
import logger from "./utils/logger";

const app = express();

app.use(express.json());
app.use(requestLogger);
app.use("/api", router);
app.use(errorHandler);

if (!env.apiKey) {
  logger.warn("API_KEY 미설정 - X-API-Key 검증을 건너뜁니다. 운영 환경에서는 반드시 설정하세요.");
}

// Express 5부터는 listen 실패(EADDRINUSE 등)가 예외를 던지지 않고 콜백의 err 인자로만 전달된다 —
// err를 받지 않으면 바인딩 실패 후에도 "running" 로그가 찍히고 프로세스가 죽지 않은 채 남는다.
app.listen(env.port, (err?: Error) => {
  if (err) {
    logger.error(`test_game_server failed to start on port ${env.port}:`, err);
    process.exit(1);
  }
  logger.info(`test_game_server running on port ${env.port}`);
});
