from locust import HttpUser, task, between


class ConfineUser(HttpUser):
    wait_time = between(1, 3)

    def on_start(self):
        r = self.client.post("/auth/login", json={"email": "test@example.com", "password": "password123"})
        token = r.json()["data"]["access_token"]
        self.headers = {"Authorization": f"Bearer {token}"}

    @task
    def search(self):
        self.client.post("/search/", json={"search_input": "radiohead creep"}, headers=self.headers)
