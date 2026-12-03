from fastapi import FastAPI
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
