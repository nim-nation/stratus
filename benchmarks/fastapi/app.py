from fastapi import Depends, FastAPI, Request
from fastapi.responses import JSONResponse, PlainTextResponse

app = FastAPI()
BIG = "x" * (1024 * 1024)


@app.get("/text", response_class=PlainTextResponse)
def text():
    return "Hello, World!"


@app.get("/json")
def json():
    return JSONResponse({"message": "Hello, World!"})


@app.get("/big", response_class=PlainTextResponse)
def big():
    return BIG


@app.get("/users/{user_id}")
def user(user_id: int):
    return {"id": user_id}


@app.post("/echo")
async def echo(request: Request):
    body = await request.body()
    return {"bytes": len(body)}


def mw(request: Request):
    request.headers.get("x-bench")


@app.get(
    "/mw",
    dependencies=[Depends(mw), Depends(mw), Depends(mw)],
    response_class=PlainTextResponse,
)
def mw_handler():
    return "ok"
