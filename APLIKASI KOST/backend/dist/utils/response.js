export class AppError extends Error {
    statusCode;
    code;
    details;
    constructor(statusCode, code, message, details = []) {
        super(message);
        this.statusCode = statusCode;
        this.code = code;
        this.details = details;
    }
}
export function sendSuccess(reply, request, data, statusCode = 200, extraMeta = {}) {
    return reply.code(statusCode).send({
        data,
        meta: {
            request_id: request.id,
            server_time: new Date().toISOString(),
            ...extraMeta,
        },
    });
}
export function sendError(reply, request, statusCode, code, message, details = []) {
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
//# sourceMappingURL=response.js.map