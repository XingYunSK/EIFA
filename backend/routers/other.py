from fastapi import APIRouter

from models.shared import StatusResponse

router = APIRouter()


@router.head("/v1/health", response_model=StatusResponse)
@router.get("/v1/health", response_model=StatusResponse)
def health_check():
    """
    Health check endpoint.
    """
    return {"status": "ok"}
