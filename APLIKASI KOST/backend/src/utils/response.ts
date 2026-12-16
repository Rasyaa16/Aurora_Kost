import { FastifyReply, FastifyRequest } from 'fastify';

export class AppError extends Error {
  public readonly statusCode: number;
  public readonly code: string;
  public readonly details: unknown[];

  constructor(statusCode: number, code: string, message: string, details: unknown[] = []) {
    super(message);
    this.statusCode = statusCode;
    this.code = code;
    this.details = details;
  }
}

export function sendSuccess<T>(
  reply: FastifyReply,
  request: FastifyRequest,
  data: T,
  statusCode = 200,
  extraMeta: Record<string, unknown> = {}
) {
  return reply.code(statusCode).send({
    data,
    meta: {
      request_id: request.id,
      server_time: new Date().toISOString(),
      ...extraMeta,
    },
  });
}

export function sendError(
  reply: FastifyReply,
  request: FastifyRequest,
  statusCode: number,
  code: string,
  message: string,
  details: unknown[] = []
) {
  return reply.code(statusCode).send({
    error: {
      code,
      message,
      details,
    },
    meta: {
      request_id: request.id,
      server_time: new Date().toISOString(),
    },
  });
}
