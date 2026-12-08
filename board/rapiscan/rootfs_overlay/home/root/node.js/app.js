
const fs = require("fs");
const ini = require('ini');
const qs = require("querystring");

const express = require("express");
const path = require("path");
const app = express();

const filename = "/etc/systemd/network/10-eth.network";
const content = fs.readFileSync(filename, "utf-8");
const config = ini.parse(content);

const update_network = (ip, mask, gateway)=>{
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
	
	fs.renameSync(filename, filename+".old");
	fs.writeFileSync(filename, inistring);
};

const network_config = config.Network;
const ipaddr = network_config.Address;
const port = 3456;

// view engine setup
app.set("views", path.join(__dirname, 'views'));
app.set("view engine", "ejs");

// GET
app.get("/", (req, res)=>{
	const settings = {
		ipAddress: ipaddr,
		subnetMask: network_config.Netmask,
		defaultGateway: network_config.Gateway
	};
	res.render("network_settings", {
		network: settings
	});
});

app.get("/ip", (req, res)=>{
	const settings = {
		ipAddress: ipaddr,
		subnetMask: network_config.Netmask,
		defaultGateway: network_config.Gateway
	};
	res.render("network_settings", {
		network: settings
	});
});

// POST
app.post("/network", (req, res)=>{
	let body = [];
	req.on ("data", (chunk)=>{
		body.push(chunk);
	});
	req.on("end", ()=>{
		body = Buffer.concat(body).toString();
		body = qs.parse(body);
		update_network(body.ipAddress, body.subnetMask, body.defaultGateway);
		// send a response back to the client
		res.statusCode =301;
		res.send("<h2>IP address is changed. Please reboot EDAQ board.</h2>");
	});
});

app.listen(port, ipaddr, (err)=>{
	if (err) throw err;
	console.log(`server is running at http://${ipaddr}:${port}`);
});





