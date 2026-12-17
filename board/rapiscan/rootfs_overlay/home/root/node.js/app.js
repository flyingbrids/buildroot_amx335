
const fs = require("fs");
const ini = require('ini');
const net = require("net");
const qs = require("querystring");
const { execFile } = require("child_process");

const express = require("express");
const path = require("path");
const app = express();

const filename = "/etc/systemd/network/10-eth.network";
const interfacesFile = "/etc/network/interfaces";
const port = 3456;

const readNetworkSettings = () => {
	const content = fs.readFileSync(filename, "utf-8");
	const config = ini.parse(content);
	const networkConfig = config.Network || {};
	return {
		ipAddress: (networkConfig.Address || "192.168.0.5").trim(),
		subnetMask: (networkConfig.Netmask || "255.255.255.0").trim(),
		defaultGateway: (networkConfig.Gateway || "192.168.0.1").trim()
	};
};

const writeInterfacesFile = (ip, mask, gateway) => {
	const interfacesContent = [
		"auto lo",
		"iface lo inet loopback",
		"",
		"auto eth0",
		"iface eth0 inet static",
		`\taddress ${ip}`,
		`\tnetmask ${mask}`,
		`\tgateway ${gateway}`,
		"\tpre-up /etc/network/nfs_check",
		"\twait_delay 15",
		""
	].join("\n");
	fs.writeFileSync(interfacesFile, interfacesContent);
};

const updateNetwork = (ip, mask, gateway) => {
	const newconfig = {
		Match: {
			Name: 'eth0'
		},
		Network: {
			Address: ip,
			Netmask: mask,
			Gateway: gateway
		}
	};
	const inistring = ini.stringify(newconfig);
	console.log("inistring:", inistring);

	if (fs.existsSync(filename)) {
		fs.renameSync(filename, filename + ".old");
	}
	fs.writeFileSync(filename, inistring);
	writeInterfacesFile(ip, mask, gateway);
};

const applyRuntimeNetwork = () => {
	execFile("/bin/sh", ["-c", "sync && ifdown eth0 && ifup eth0"], (err, stdout, stderr) => {
		if (err) {
			console.error("Failed to apply network settings:", err.message, stderr);
			return;
		}
		console.log("Network interface eth0 reloaded:", stdout);
	});
};

// view engine setup
app.set("views", path.join(__dirname, 'views'));
app.set("view engine", "ejs");

// GET
app.get("/", (req, res) => {
	res.render("network_settings", {
		network: readNetworkSettings()
	});
});

app.get("/ip", (req, res) => {
	res.render("network_settings", {
		network: readNetworkSettings()
	});
});

// POST
app.post("/network", (req, res) => {
	let body = [];
	req.on("data", (chunk) => {
		body.push(chunk);
	});
	req.on("end", () => {
		const raw = Buffer.concat(body).toString();
		const parsed = qs.parse(raw);
		const ip = (parsed.ipAddress || "").trim();
		const mask = (parsed.subnetMask || "").trim();
		const gw = (parsed.defaultGateway || "").trim();

		if (!net.isIPv4(ip) || !net.isIPv4(mask) || !net.isIPv4(gw)) {
			res.status(400).send("<h2>Invalid IPv4 address, subnet mask, or gateway.</h2>");
			return;
		}

		updateNetwork(ip, mask, gw);
		res.status(200).send(
			`<h2>IP address updated to ${ip} and applied.</h2>` +
			`<p>Reconnect at <a href="http://${ip}:${port}/">http://${ip}:${port}/</a>.</p>`
		);
		setTimeout(applyRuntimeNetwork, 200);
	});
});

app.listen(port, "0.0.0.0", (err) => {
	if (err) throw err;
	console.log(`server is running on http://0.0.0.0:${port}`);
});





