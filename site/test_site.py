import re
import unittest
from urllib.parse import urlsplit

from build import GUIDES, OUT, candidate, releases


def release(tag):
    archive = f"AppPublisher-{tag[1:]}+5-Windows-x64.zip"
    return {
        "tag_name": tag, "draft": False, "prerelease": "-beta." in tag,
        "published_at": "2026-01-01T00:00:00Z",
        "assets": [{"name": name, "size": 1, "state": "uploaded"}
                   for name in [archive, archive + ".sha256", "AppPublisher-Setup.exe", "windows-x64.p7m"]],
    }


class WebsiteTest(unittest.TestCase):
    def test_downloads_use_numeric_versions_and_complete_public_assets(self):
        draft = release("v2.0.0")
        draft["draft"] = True
        partial = release("v1.1.0")
        partial["assets"][-1]["state"] = "open"
        older = release("v1.0.0-beta.9")
        newest = release("v1.0.0-beta.10")
        entries = releases([[draft, partial, older], [newest]])
        self.assertIs(candidate(entries)[0], newest)
        stable = release("v1.0.0")
        self.assertIs(candidate(releases([[stable, newest]]))[0], stable)
        with self.assertRaises(ValueError):
            candidate(releases([[draft, partial]]))

    def test_project_relative_links(self):
        for name in ["index", "download", "changes", *GUIDES]:
            page = (OUT / f"{name}.html").read_text(encoding="utf-8")
            self.assertEqual(page.count("<h1>"), 1)
            for link in re.findall(r'(?:href|src|srcset)="([^"]+)"', page):
                url = urlsplit(link)
                if url.scheme == "https":
                    self.assertNotIn("/releases/latest/", link)
                    continue
                self.assertFalse(url.scheme or url.netloc, link)
                path = (OUT / (url.path or ".")).resolve()
                self.assertTrue(path.is_relative_to(OUT) and path.exists(), (name, link))
            self.assertNotIn("windows-x64.p7m", page)

    def test_windows_package_links(self):
        html = (OUT / "download.html").read_text(encoding="utf-8")
        tag = re.search(r'/releases/download/([^/]+)/AppPublisher-Setup.exe', html)[1]
        self.assertIn(f"/archive/refs/tags/{tag}.zip", html)
        self.assertIn(f"/releases/download/{tag}/AppPublisher-{tag[1:]}%2B", html)
